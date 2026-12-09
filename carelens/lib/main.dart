import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

void main() {
  runApp(const CareLensApp());
}

const Color tealColor = Color(0xFF0F766E);
const Color redColor = Color(0xFFC8452F);
const Color greenColor = Color(0xFF2F7D4F);
const Color backgroundColor = Color(0xFFF5F8F7);
const Color borderColor = Color(0xFFE3EAE8);
const Color mutedTextColor = Color(0xFF6B7775);

class PriceRecord {
  const PriceRecord({
    required this.shop,
    required this.price,
    required this.date,
    this.url,
  });

  /// Creates a [PriceRecord] from a decoded JSON map.
  ///
  /// Accepts legacy records without a `'url'` field by defaulting [url] to
  /// `null`.
  factory PriceRecord.fromJson(Map<String, Object?> json) {
    final rawUrl = json['url'] is String
        ? (json['url']! as String).trim()
        : null;
    return PriceRecord(
      shop: json['shop']! as String,
      price: (json['price']! as num).toInt(),
      date: DateTime.parse(json['date']! as String),
      url: (rawUrl == null || rawUrl.isEmpty) ? null : rawUrl,
    );
  }

  final String shop;
  final int price;
  final DateTime date;
  final String? url;

  String get dateLabel => '${date.month}/${date.day}';

  /// Converts this price record into a JSON-encodable map.
  Map<String, Object?> toJson() => <String, Object?>{
    'shop': shop,
    'price': price,
    'date': date.toIso8601String(),
    if (url != null) 'url': url,
  };
}

class Product {
  Product({
    required this.name,
    required this.category,
    List<PriceRecord>? records,
  }) : records = records ?? <PriceRecord>[];

  /// Creates a [Product] and its [records] from a decoded JSON map.
  factory Product.fromJson(Map<String, Object?> json) {
    final rawRecords = json['records'] as List<Object?>? ?? const [];
    return Product(
      name: json['name']! as String,
      category: json['category']! as String,
      records: [
        for (final item in rawRecords)
          PriceRecord.fromJson(item! as Map<String, Object?>),
      ],
    );
  }

  final String name;
  final String category;
  final List<PriceRecord> records;

  PriceRecord? get lowest {
    if (records.isEmpty) return null;
    PriceRecord best = records.first;
    for (final record in records) {
      if (record.price < best.price) best = record;
    }
    return best;
  }

  /// Converts this product and its [records] into a JSON-encodable map.
  Map<String, Object?> toJson() => <String, Object?>{
    'name': name,
    'category': category,
    'records': [for (final record in records) record.toJson()],
  };
}

/// Persists and restores [Product] lists using [SharedPreferences].
class _ProductStorage {
  static const String _storageKey = 'carelens_products_v1';

  /// Loads stored products, returning an empty list when missing or malformed.
  Future<List<Product>> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw == null || raw.trim().isEmpty) return <Product>[];

      final decoded = jsonDecode(raw);
      if (decoded is! List<Object?>) return <Product>[];

      final loaded = <Product>[];
      for (final item in decoded) {
        if (item is Map<Object?, Object?>) {
          try {
            loaded.add(Product.fromJson(Map<String, Object?>.from(item)));
          } catch (_) {
            // Skip malformed product entries without crashing the app.
          }
        }
      }
      return loaded;
    } catch (_) {
      return <Product>[];
    }
  }

  /// Saves [products] as JSON to [SharedPreferences].
  Future<void> save(List<Product> products) async {
    try {
      final encoded = jsonEncode([
        for (final product in products) product.toJson(),
      ]);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storageKey, encoded);
    } catch (_) {
      // Ignore storage errors so the UI remains usable.
    }
  }
}

String formatWon(int value) {
  final text = value.toString();
  final buffer = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    if (i > 0 && (text.length - i) % 3 == 0) buffer.write(',');
    buffer.write(text[i]);
  }
  return '${buffer.toString()}원';
}

BoxDecoration cardDecoration({Color border = borderColor, double width = 1}) {
  return BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(16),
    border: Border.all(color: border, width: width),
  );
}

/// Callback signature for opening an external product [Uri].
typedef UrlLauncher = Future<bool> Function(Uri uri);

Future<bool> _defaultLaunchUrl(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// Validates an optional product URL, allowing only `http://` or `https://`.
///
/// Returns `null` for blank input, the trimmed URL when valid, or an error
/// message when invalid.
({String? url, String? error}) _parseOptionalHttpUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return (url: null, error: null);

  final lower = trimmed.toLowerCase();
  if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
    return (url: null, error: '상품 주소는 http:// 또는 https://로 시작해야 합니다');
  }

  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    return (url: null, error: '올바른 상품 주소를 입력해 주세요');
  }

  return (url: trimmed, error: null);
}

class CareLensApp extends StatelessWidget {
  const CareLensApp({super.key, this.urlLauncher});

  final UrlLauncher? urlLauncher;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CareLens',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: tealColor),
        scaffoldBackgroundColor: backgroundColor,
        useMaterial3: true,
      ),
      home: ProductListPage(urlLauncher: urlLauncher),
    );
  }
}

class CategoryChip extends StatelessWidget {
  const CategoryChip({super.key, required this.category});

  final String category;

  @override
  Widget build(BuildContext context) {
    final bool isSupplement = category == '영양제';
    final Color background = isSupplement
        ? const Color(0xFFDDF1EE)
        : const Color(0xFFFBE3DF);
    final Color foreground = isSupplement ? tealColor : redColor;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        category,
        style: TextStyle(
          color: foreground,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class ProductListPage extends StatefulWidget {
  const ProductListPage({super.key, this.urlLauncher});

  final UrlLauncher? urlLauncher;

  @override
  State<ProductListPage> createState() => _ProductListPageState();
}

class _ProductListPageState extends State<ProductListPage> {
  final _storage = _ProductStorage();
  final List<Product> _products = [];
  bool _hasMutatedBeforeLoad = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadProducts());
  }

  Future<void> _loadProducts() async {
    final loaded = await _storage.load();
    if (!mounted || loaded.isEmpty) return;
    setState(() {
      if (_hasMutatedBeforeLoad) {
        _products.insertAll(0, loaded);
      } else {
        _products
          ..clear()
          ..addAll(loaded);
      }
    });
    if (_hasMutatedBeforeLoad) {
      await _storage.save(_products);
      if (!mounted) return;
    }
  }

  Future<void> _addProduct() async {
    final product = await showDialog<Product>(
      context: context,
      builder: (_) => const AddProductDialog(),
    );
    if (!mounted) return;
    if (product == null) return;
    setState(() {
      _hasMutatedBeforeLoad = true;
      _products.add(product);
    });
    await _storage.save(_products);
    if (!mounted) return;
  }

  Future<void> _openDetail(Product product) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ProductDetailPage(
          product: product,
          urlLauncher: widget.urlLauncher,
          onChanged: () async {
            _hasMutatedBeforeLoad = true;
            await _storage.save(_products);
          },
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
  }

  Widget _buildCard(Product product) {
    final lowest = product.lowest;
    final bool isSupplement = product.category == '영양제';
    final String summary = lowest == null
        ? '가격 기록 없음'
        : '최저 ${formatWon(lowest.price)} · ${lowest.shop}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _openDetail(product),
          child: Ink(
            padding: const EdgeInsets.all(14),
            decoration: cardDecoration(),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: isSupplement
                        ? const Color(0xFFDDF1EE)
                        : const Color(0xFFFBE3DF),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    String.fromCharCode(product.name.runes.first),
                    style: TextStyle(
                      color: isSupplement ? tealColor : redColor,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CategoryChip(category: product.category),
                      const SizedBox(height: 4),
                      Text(
                        product.name,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        summary,
                        style: const TextStyle(
                          color: mutedTextColor,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: tealColor,
        foregroundColor: Colors.white,
        title: const Row(
          children: [
            Icon(Icons.grid_view_rounded),
            SizedBox(width: 8),
            Text('내 제품'),
          ],
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Expanded(
              child: _products.isEmpty
                  ? const Center(child: Text('제품을 추가해 주세요'))
                  : ListView.builder(
                      itemCount: _products.length,
                      itemBuilder: (context, index) =>
                          _buildCard(_products[index]),
                    ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton(
                key: const Key('openAddButton'),
                style: FilledButton.styleFrom(
                  backgroundColor: tealColor,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: _addProduct,
                child: const Text('+ 제품 추가'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AddProductDialog extends StatefulWidget {
  const AddProductDialog({super.key});

  @override
  State<AddProductDialog> createState() => _AddProductDialogState();
}

class _AddProductDialogState extends State<AddProductDialog> {
  final TextEditingController _nameController = TextEditingController();
  String _category = '화장품';
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _save() {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '제품 이름을 입력해 주세요');
      return;
    }
    Navigator.of(context).pop(Product(name: name, category: _category));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('제품 추가'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('nameField'),
            controller: _nameController,
            decoration: InputDecoration(
              labelText: '제품 이름',
              border: const OutlineInputBorder(),
              errorText: _error,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              for (final category in const ['화장품', '영양제'])
                ChoiceChip(
                  label: Text(category),
                  selected: _category == category,
                  onSelected: (_) => setState(() => _category = category),
                ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('취소'),
        ),
        FilledButton(
          key: const Key('addButton'),
          onPressed: _save,
          child: const Text('추가'),
        ),
      ],
    );
  }
}

class ProductDetailPage extends StatefulWidget {
  const ProductDetailPage({
    super.key,
    required this.product,
    this.onChanged,
    this.urlLauncher,
  });

  final Product product;
  final Future<void> Function()? onChanged;
  final UrlLauncher? urlLauncher;

  @override
  State<ProductDetailPage> createState() => _ProductDetailPageState();
}

class _ProductDetailPageState extends State<ProductDetailPage> {
  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openShopLink(PriceRecord record) async {
    final rawUrl = record.url?.trim();
    if (rawUrl == null || rawUrl.isEmpty) {
      _showMessage('${record.shop} 바로가기는 다음 단계에서 연결합니다');
      return;
    }

    final uri = Uri.tryParse(rawUrl);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      _showMessage('올바른 상품 주소가 아닙니다');
      return;
    }

    final launcher = widget.urlLauncher ?? _defaultLaunchUrl;
    var launched = false;
    try {
      launched = await launcher(uri);
    } catch (_) {
      launched = false;
    }
    if (!mounted) return;
    if (!launched) {
      _showMessage('${record.shop} 상품 주소를 열 수 없습니다');
    }
  }

  Future<void> _recordPrice() async {
    final record = await Navigator.of(context).push<PriceRecord>(
      MaterialPageRoute<PriceRecord>(
        builder: (_) => PriceRecordPage(product: widget.product),
      ),
    );
    if (!mounted) return;
    if (record == null) return;
    setState(() => widget.product.records.add(record));
    await widget.onChanged?.call();
    if (!mounted) return;
  }

  Widget _buildRecordRow(PriceRecord record, bool isLowest) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: cardDecoration(
        border: isLowest ? greenColor : borderColor,
        width: isLowest ? 2 : 1,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      formatWon(record.price),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (isLowest)
                      Container(
                        margin: const EdgeInsets.only(left: 8),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFDDF1E5),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text(
                          '최저',
                          style: TextStyle(
                            color: greenColor,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${record.shop} · ${record.dateLabel} 기록',
                  style: const TextStyle(color: mutedTextColor, fontSize: 13),
                ),
              ],
            ),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: greenColor),
            onPressed: () => unawaited(_openShopLink(record)),
            child: const Text('바로가기'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final product = widget.product;
    final lowest = product.lowest;
    final String summary = lowest == null
        ? '가격 기록 없음'
        : '기록 ${product.records.length}곳 · 최저 ${formatWon(lowest.price)}';
    return Scaffold(
      appBar: AppBar(
        backgroundColor: greenColor,
        foregroundColor: Colors.white,
        title: const Row(
          children: [Icon(Icons.north_east), SizedBox(width: 8), Text('가격 확인')],
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Expanded(
              child: ListView(
                children: [
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(14),
                    decoration: cardDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CategoryChip(category: product.category),
                        const SizedBox(height: 4),
                        Text(
                          product.name,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          summary,
                          style: const TextStyle(
                            color: mutedTextColor,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  for (final record in product.records)
                    _buildRecordRow(record, identical(record, lowest)),
                ],
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: OutlinedButton(
                key: const Key('recordButton'),
                onPressed: _recordPrice,
                child: const Text('가격 기록하기'),
              ),
            ),
            if (lowest != null) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: greenColor,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: () => unawaited(_openShopLink(lowest)),
                  child: Text('${lowest.shop} 바로 들어가기'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class PriceRecordPage extends StatefulWidget {
  const PriceRecordPage({super.key, required this.product});

  final Product product;

  @override
  State<PriceRecordPage> createState() => _PriceRecordPageState();
}

class _PriceRecordPageState extends State<PriceRecordPage> {
  final TextEditingController _shopController = TextEditingController();
  final TextEditingController _priceController = TextEditingController();
  final TextEditingController _urlController = TextEditingController();
  final DateTime _now = DateTime.now();
  String? _error;

  @override
  void dispose() {
    _shopController.dispose();
    _priceController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  void _save() {
    final shop = _shopController.text.trim();
    final price = int.tryParse(
      _priceController.text.replaceAll(',', '').replaceAll('원', '').trim(),
    );
    if (shop.isEmpty || price == null || price <= 0) {
      setState(() => _error = '판매처와 0보다 큰 가격을 입력해 주세요');
      return;
    }
    final urlCheck = _parseOptionalHttpUrl(_urlController.text);
    if (urlCheck.error != null) {
      setState(() => _error = urlCheck.error);
      return;
    }
    Navigator.of(
      context,
    ).pop(PriceRecord(shop: shop, price: price, date: _now, url: urlCheck.url));
  }

  Widget _section(String label, Widget child) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(color: mutedTextColor, fontSize: 12),
          ),
          const SizedBox(height: 4),
          child,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: redColor,
        foregroundColor: Colors.white,
        title: const Row(
          children: [
            Icon(Icons.edit_outlined),
            SizedBox(width: 8),
            Text('가격 기록'),
          ],
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            _section(
              '제품',
              Text(
                widget.product.name,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            _section(
              '판매처',
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final name in const ['쇼핑몰 A', '쇼핑몰 B', '쇼핑몰 C'])
                        ChoiceChip(
                          label: Text(name),
                          selected: _shopController.text == name,
                          onSelected: (_) =>
                              setState(() => _shopController.text = name),
                        ),
                    ],
                  ),
                  TextField(
                    key: const Key('shopField'),
                    controller: _shopController,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      hintText: '판매처 이름을 직접 입력할 수도 있어요',
                      border: InputBorder.none,
                    ),
                  ),
                ],
              ),
            ),
            _section(
              '가격',
              TextField(
                key: const Key('priceField'),
                controller: _priceController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  hintText: '예: 24900',
                  border: InputBorder.none,
                  isDense: true,
                ),
              ),
            ),
            _section(
              '상품 주소 (선택)',
              TextField(
                key: const Key('urlField'),
                controller: _urlController,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  hintText: '예: https://shop.example.com/item',
                  border: InputBorder.none,
                  isDense: true,
                ),
              ),
            ),
            _section(
              '기록 날짜',
              Text(
                '${_now.month}/${_now.day}',
                style: const TextStyle(fontSize: 16),
              ),
            ),
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFFBEDEA),
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Text('쇼핑몰에서 확인한 가격을 직접 입력합니다'),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton(
                key: const Key('saveButton'),
                style: FilledButton.styleFrom(
                  backgroundColor: redColor,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: _save,
                child: const Text('기록하기'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
