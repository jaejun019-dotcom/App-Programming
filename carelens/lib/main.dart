import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

/// CareLens MVP
/// 핵심 가치: 제품을 한눈에 모아 보고 → 가격을 직접 기록해 확인한 뒤 → 쇼핑몰로 바로가기.
/// 로그인·서버·크롤링 없이 기기에만 저장한다.

const storageKey = 'carelens_mvp_v1';
const shopNames = ['쿠팡', '올리브영', '네이버 쇼핑', 'iHerb'];
const customShopLabel = '직접 입력';
const categories = ['화장품', '영양제'];
const priceNotice = '직접 입력한 가격이며, 실제 판매가와 다를 수 있습니다.';

typedef UrlLauncher = Future<bool> Function(Uri uri);

Future<bool> defaultLauncher(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// 판매처별 검색 주소. 직접 입력한 판매처는 네이버 검색으로 연결한다.
Uri shopUrl(String shop, String name) {
  final q = Uri.encodeComponent(name);
  switch (shop) {
    case '쿠팡':
      return Uri.parse('https://www.coupang.com/np/search?q=$q');
    case '올리브영':
      return Uri.parse(
        'https://www.oliveyoung.co.kr/store/search/getSearchMain.do?query=$q',
      );
    case '네이버 쇼핑':
      return Uri.parse('https://search.shopping.naver.com/search/all?query=$q');
    case 'iHerb':
      return Uri.parse('https://kr.iherb.com/search?kw=$q');
    default:
      return Uri.parse(
        'https://search.naver.com/search.naver'
        '?query=${Uri.encodeComponent(shop)}+$q',
      );
  }
}

String formatWon(int n) {
  final s = n.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (m) => ',',
  );
  return '$s원';
}

String dateString(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

class PriceRecord {
  const PriceRecord({
    required this.shop,
    required this.price,
    required this.date,
  });

  final String shop;
  final int price;
  final String date; // yyyy-MM-dd

  Map<String, dynamic> toJson() => {'shop': shop, 'price': price, 'date': date};

  factory PriceRecord.fromJson(Map<String, dynamic> json) => PriceRecord(
    shop: json['shop'] as String,
    price: (json['price'] as num).toInt(),
    date: json['date'] as String,
  );
}

class Product {
  Product({
    required this.id,
    required this.name,
    required this.category,
    List<PriceRecord>? records,
  }) : records = records ?? [];

  final int id;
  final String name;
  final String category;
  final List<PriceRecord> records;

  /// 판매처별 현재 가격: 가장 최근 날짜, 날짜가 같으면 나중에 입력한 기록.
  List<PriceRecord> currentPrices() {
    final map = <String, int>{}; // shop -> records 인덱스
    for (var i = 0; i < records.length; i++) {
      final r = records[i];
      final cur = map[r.shop];
      if (cur == null || r.date.compareTo(records[cur].date) >= 0) {
        map[r.shop] = i;
      }
    }
    return map.values.map((i) => records[i]).toList();
  }

  /// 가장 싼 판매처(동률이면 먼저 나온 것). 기록이 없으면 null.
  PriceRecord? lowest() {
    PriceRecord? best;
    for (final r in currentPrices()) {
      if (best == null || r.price < best.price) best = r;
    }
    return best;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'category': category,
    'records': records.map((r) => r.toJson()).toList(),
  };

  factory Product.fromJson(Map<String, dynamic> json) => Product(
    id: (json['id'] as num).toInt(),
    name: json['name'] as String,
    category: json['category'] as String,
    records: (json['records'] as List)
        .map((e) => PriceRecord.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
}

class ProductStore extends ChangeNotifier {
  final List<Product> products = [];
  int _nextId = 1;

  Product? byId(int id) {
    for (final p in products) {
      if (p.id == id) return p;
    }
    return null;
  }

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(storageKey);
      if (raw == null) return;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      products
        ..clear()
        ..addAll(
          (data['products'] as List).map(
            (e) => Product.fromJson(e as Map<String, dynamic>),
          ),
        );
      _nextId = (data['nextId'] as num?)?.toInt() ?? products.length + 1;
      notifyListeners();
    } on Object {
      // 깨진 저장 데이터는 무시하고 빈 상태로 시작한다.
    }
  }

  Future<void> _save() async {
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        storageKey,
        jsonEncode({
          'products': products.map((p) => p.toJson()).toList(),
          'nextId': _nextId,
        }),
      );
    } on Object {
      // 저장 실패는 화면 동작에 영향을 주지 않는다.
    }
  }

  Future<void> addProduct(String name, String category) {
    products.insert(
      0,
      Product(id: _nextId++, name: name, category: category),
    );
    return _save();
  }

  Future<void> addRecord(int productId, PriceRecord record) {
    byId(productId)?.records.add(record);
    return _save();
  }

  Future<void> addSamples() {
    final now = DateTime.now();
    String ago(int days) =>
        dateString(DateTime(now.year, now.month, now.day - days));
    void add(String name, String category, List<PriceRecord> records) {
      products.add(
        Product(
          id: _nextId++,
          name: name,
          category: category,
          records: records,
        ),
      );
    }

    add('닥터지 레드 블레미쉬 수딩 크림', '화장품', [
      PriceRecord(shop: '쿠팡', price: 24500, date: ago(6)),
      PriceRecord(shop: '쿠팡', price: 22900, date: ago(1)),
      PriceRecord(shop: '올리브영', price: 27600, date: ago(3)),
      PriceRecord(shop: '네이버 쇼핑', price: 23800, date: ago(2)),
    ]);
    add('종근당건강 프로메가 오메가3', '영양제', [
      PriceRecord(shop: '올리브영', price: 20900, date: ago(4)),
      PriceRecord(shop: '쿠팡', price: 21500, date: ago(2)),
      PriceRecord(shop: 'iHerb', price: 19800, date: ago(5)),
    ]);
    add('라운드랩 자작나무 선크림', '화장품', []);
    return _save();
  }

  Future<void> reset() {
    products.clear();
    _nextId = 1;
    return _save();
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = ProductStore();
  await store.load();
  runApp(CareLensApp(store: store));
}

const _teal = Color(0xFF0D9488);

class CareLensApp extends StatelessWidget {
  const CareLensApp({
    super.key,
    required this.store,
    this.launcher = defaultLauncher,
  });

  final ProductStore store;
  final UrlLauncher launcher;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CareLens',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: _teal),
        scaffoldBackgroundColor: const Color(0xFFF8FAFC),
        useMaterial3: true,
      ),
      builder: (context, child) => ColoredBox(
        color: const Color(0xFFE9EDF0),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: child,
          ),
        ),
      ),
      home: HomePage(store: store, launcher: launcher),
    );
  }
}

Color _categoryColor(String category) =>
    category == '영양제' ? const Color(0xFF047857) : const Color(0xFFDB2777);

class CategoryBadge extends StatelessWidget {
  const CategoryBadge(this.category, {super.key});

  final String category;

  @override
  Widget build(BuildContext context) {
    final c = _categoryColor(category);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        category,
        style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.bold),
      ),
    );
  }
}

/// 헤더의 작은 [샘플 데이터 채우기] [초기화] 버튼.
class HeaderActions extends StatelessWidget {
  const HeaderActions({super.key, required this.store});

  final ProductStore store;

  Future<void> _confirmReset(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('초기화'),
        content: const Text('저장된 제품과 가격 기록을 모두 지울까요?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('취소'),
          ),
          TextButton(
            key: const Key('confirmReset'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('지우기'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    await store.reset();
  }

  @override
  Widget build(BuildContext context) {
    const small = TextStyle(fontSize: 11);
    const compact = VisualDensity.compact;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextButton(
          key: const Key('sampleButton'),
          style: TextButton.styleFrom(
            visualDensity: compact,
            padding: const EdgeInsets.symmetric(horizontal: 6),
          ),
          onPressed: store.addSamples,
          child: const Text('샘플 데이터 채우기', style: small),
        ),
        TextButton(
          key: const Key('resetButton'),
          style: TextButton.styleFrom(
            visualDensity: compact,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            foregroundColor: Colors.red.shade600,
          ),
          onPressed: () => _confirmReset(context),
          child: const Text('초기화', style: small),
        ),
        const SizedBox(width: 4),
      ],
    );
  }
}

class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.store, required this.launcher});

  final ProductStore store;
  final UrlLauncher launcher;

  Future<void> _addProduct(BuildContext context) async {
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (_) => const AddProductDialog(),
    );
    if (result != null) await store.addProduct(result.$1, result.$2);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        title: const Text(
          'CareLens',
          style: TextStyle(color: _teal, fontWeight: FontWeight.w800),
        ),
        actions: [HeaderActions(store: store)],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('addProductButton'),
        onPressed: () => _addProduct(context),
        backgroundColor: _teal,
        foregroundColor: Colors.white,
        label: const Text('+ 제품 추가'),
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          if (store.products.isEmpty) {
            return const Center(
              child: Text(
                '제품을 추가해 주세요',
                style: TextStyle(color: Colors.black45, fontSize: 16),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
            itemCount: store.products.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (context, i) {
              final p = store.products[i];
              return ProductCard(
                product: p,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => DetailPage(
                      store: store,
                      productId: p.id,
                      launcher: launcher,
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class ProductCard extends StatelessWidget {
  const ProductCard({super.key, required this.product, required this.onTap});

  final Product product;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final low = product.lowest();
    return Card(
      key: Key('product_${product.id}'),
      margin: EdgeInsets.zero,
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CategoryBadge(product.category),
                    const SizedBox(height: 8),
                    Text(
                      product.name,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (low == null)
                      const Text(
                        '가격 미기록',
                        style: TextStyle(color: Colors.black45),
                      )
                    else
                      Text.rich(
                        TextSpan(
                          children: [
                            const TextSpan(text: '최저 '),
                            TextSpan(
                              text: formatWon(low.price),
                              style: const TextStyle(
                                color: Color(0xFF0F766E),
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            TextSpan(text: ' · ${low.shop}'),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: Colors.black38),
            ],
          ),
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
  final _name = TextEditingController();
  String _category = categories.first;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '제품 이름을 입력해 주세요.');
      return;
    }
    Navigator.pop(context, (name, _category));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('제품 추가'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            key: const Key('nameField'),
            controller: _name,
            autofocus: true,
            maxLength: 60,
            decoration: const InputDecoration(
              labelText: '제품 이름',
              hintText: '예: 닥터지 수딩 크림',
            ),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 8),
          const Text('카테고리', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final c in categories)
                ChoiceChip(
                  key: Key('category_$c'),
                  label: Text(c),
                  selected: _category == c,
                  onSelected: (_) => setState(() => _category = c),
                ),
            ],
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _error!,
                key: const Key('productError'),
                style: TextStyle(color: Colors.red.shade600),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('취소'),
        ),
        FilledButton(
          key: const Key('saveProduct'),
          onPressed: _submit,
          child: const Text('저장'),
        ),
      ],
    );
  }
}

class DetailPage extends StatelessWidget {
  const DetailPage({
    super.key,
    required this.store,
    required this.productId,
    required this.launcher,
  });

  final ProductStore store;
  final int productId;
  final UrlLauncher launcher;

  Future<void> _addPrice(BuildContext context) async {
    final record = await showDialog<PriceRecord>(
      context: context,
      builder: (_) => const AddPriceDialog(),
    );
    if (record != null) await store.addRecord(productId, record);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        title: const Text(
          '가격 확인',
          style: TextStyle(color: _teal, fontWeight: FontWeight.w800),
        ),
        actions: [HeaderActions(store: store)],
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final p = store.byId(productId);
          if (p == null) return const SizedBox.shrink();
          final prices = p.currentPrices()
            ..sort((a, b) => a.price.compareTo(b.price));
          final lowPrice = prices.isEmpty ? null : prices.first.price;
          final history = [
            for (var i = 0; i < p.records.length; i++) (i, p.records[i]),
          ]..sort((a, b) {
              final c = b.$2.date.compareTo(a.$2.date);
              return c != 0 ? c : b.$1.compareTo(a.$1);
            });

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: CategoryBadge(p.category),
              ),
              const SizedBox(height: 4),
              Text(
                p.name,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                key: const Key('goLowestButton'),
                style: FilledButton.styleFrom(
                  backgroundColor: _teal,
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: prices.isEmpty
                    ? null
                    : () => launcher(shopUrl(prices.first.shop, p.name)),
                child: const Text('최저가 판매처로 바로가기'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                key: const Key('addPriceButton'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  foregroundColor: _teal,
                  side: const BorderSide(color: _teal),
                ),
                onPressed: () => _addPrice(context),
                child: const Text('+ 가격 기록하기'),
              ),
              const SizedBox(height: 24),
              const Text(
                '판매처별 현재 가격',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              if (prices.isEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 40),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: const Text(
                    '아직 기록된 가격이 없어요',
                    style: TextStyle(color: Colors.black45),
                  ),
                ),
              for (final r in prices)
                ShopTile(
                  record: r,
                  isLowest: r.price == lowPrice,
                  onGo: () => launcher(shopUrl(r.shop, p.name)),
                ),
              if (history.isNotEmpty) ...[
                const SizedBox(height: 24),
                const Text(
                  '전체 기록',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                for (final h in history)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Text(
                      '${h.$2.date} · ${h.$2.shop} · ${formatWon(h.$2.price)}',
                      style: const TextStyle(color: Colors.black54),
                    ),
                  ),
              ],
              const SizedBox(height: 24),
              const Text(
                priceNotice,
                style: TextStyle(color: Colors.black45, fontSize: 12),
              ),
            ],
          );
        },
      ),
    );
  }
}

class ShopTile extends StatelessWidget {
  const ShopTile({
    super.key,
    required this.record,
    required this.isLowest,
    required this.onGo,
  });

  final PriceRecord record;
  final bool isLowest;
  final VoidCallback onGo;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: Key('shop_${record.shop}'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isLowest ? _teal : const Color(0xFFE2E8F0),
          width: isLowest ? 2 : 1,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        record.shop,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (isLowest) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: _teal,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: const Text(
                          '최저가',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                Text(
                  formatWon(record.price),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  '${record.date} 기록',
                  style: const TextStyle(color: Colors.black45, fontSize: 12),
                ),
              ],
            ),
          ),
          FilledButton.tonal(
            key: Key('go_${record.shop}'),
            onPressed: onGo,
            child: const Text('바로가기'),
          ),
        ],
      ),
    );
  }
}

class AddPriceDialog extends StatefulWidget {
  const AddPriceDialog({super.key});

  @override
  State<AddPriceDialog> createState() => _AddPriceDialogState();
}

class _AddPriceDialogState extends State<AddPriceDialog> {
  final _custom = TextEditingController();
  final _price = TextEditingController();
  String _shop = shopNames.first;
  DateTime _date = DateTime.now();
  String? _error;

  @override
  void dispose() {
    _custom.dispose();
    _price.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year, now.month, now.day),
    );
    if (picked != null) setState(() => _date = picked);
  }

  void _submit() {
    var shop = _shop;
    if (shop == customShopLabel) {
      shop = _custom.text.trim();
      if (shop.isEmpty) {
        setState(() => _error = '판매처 이름을 입력해 주세요.');
        return;
      }
    }
    final raw = _price.text.trim().replaceAll(',', '');
    final price = RegExp(r'^\d+$').hasMatch(raw) ? int.tryParse(raw) : null;
    if (price == null || price <= 0) {
      setState(() => _error = '가격은 0보다 큰 숫자로 입력해 주세요.');
      return;
    }
    Navigator.pop(
      context,
      PriceRecord(shop: shop, price: price, date: dateString(_date)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('가격 기록'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            priceNotice,
            key: const Key('priceNotice'),
            style: TextStyle(color: Colors.red.shade400, fontSize: 12),
          ),
          const SizedBox(height: 16),
          const Text('판매처', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final s in [...shopNames, customShopLabel])
                ChoiceChip(
                  key: Key('shopChip_$s'),
                  label: Text(s),
                  selected: _shop == s,
                  onSelected: (_) => setState(() => _shop = s),
                ),
            ],
          ),
          if (_shop == customShopLabel)
            TextField(
              key: const Key('customShopField'),
              controller: _custom,
              maxLength: 30,
              decoration: const InputDecoration(hintText: '판매처 이름 입력'),
            ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('priceField'),
            controller: _price,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: '가격 (원)',
              hintText: '예: 18900',
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  '기록 날짜  ${dateString(_date)}',
                  key: const Key('dateText'),
                ),
              ),
              TextButton(
                key: const Key('dateButton'),
                onPressed: _pickDate,
                child: const Text('변경'),
              ),
            ],
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                key: const Key('priceError'),
                style: TextStyle(color: Colors.red.shade600),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('취소'),
        ),
        FilledButton(
          key: const Key('savePrice'),
          onPressed: _submit,
          child: const Text('기록하기'),
        ),
      ],
    );
  }
}
