import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

/// CareLens MVP
/// 핵심 가치: 제품을 한눈에 모아 보고 → 가격을 직접 기록해 확인한 뒤 → 쇼핑몰로 바로가기.
/// 로그인·서버·크롤링 없이 기기에만 저장한다.

const storageKey = 'carelens_v2';

/// 개발·연습 중에 쓰던 저장 위치. 최종 버전에서는 읽지 않고 지운다.
const legacyStorageKeys = ['carelens_mvp_v1'];
const shopNames = ['쿠팡', '올리브영', '네이버 쇼핑', 'iHerb'];
const customShopLabel = '직접 입력';
const categories = ['화장품', '영양제'];
const priceNotice = '직접 입력한 가격이며, 실제 판매가와 다를 수 있습니다.';

typedef UrlLauncher = Future<bool> Function(Uri uri);

Future<bool> defaultLauncher(Uri uri) =>
    launchUrl(uri, mode: LaunchMode.externalApplication);

/// 발표 시연 제품. 이름에 '수딩크림'(띄어쓰기 무시)이 들어가면, 올리브영은 직접 확인한
/// 실제 판매가와 상품 페이지를 쓰고 나머지 판매처는 정해 둔 예시 가격을 쓴다.
const demoKeyword = '수딩크림';
const demoCheckedShop = '올리브영';
const demoCheckedPrice = 25600;
const demoCheckedDate = '2026-12-10';
const demoProductUrl =
    'https://www.oliveyoung.co.kr/store/goods/getGoodsDetail.do'
    '?goodsNo=A000000255752';
const demoExamplePrices = {'쿠팡': 27900, '네이버 쇼핑': 26400, 'iHerb': 28900};

bool isDemoProduct(String name) =>
    name.replaceAll(RegExp(r'\s'), '').contains(demoKeyword);

/// 판매처별 검색 주소. 직접 입력한 판매처는 네이버 검색으로 연결한다.
/// 시연 제품의 올리브영은 검색 대신 상품 페이지를 바로 연다.
Uri shopUrl(String shop, String name) {
  if (shop == demoCheckedShop && isDemoProduct(name)) {
    return Uri.parse(demoProductUrl);
  }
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

String groupDigits(String digits) =>
    digits.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',');

String formatWon(int n) => '${groupDigits(n.toString())}원';

/// 가격 입력칸: 숫자만 받고 세 자리마다 쉼표를 넣는다.
class ThousandsFormatter extends TextInputFormatter {
  const ThousandsFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var digits = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length > 9) digits = digits.substring(0, 9);
    final text = groupDigits(digits);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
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
    this.purchased = false,
  });

  final String shop;
  final int price;
  final String date; // yyyy-MM-dd

  /// 내가 실제로 산 가격인지. 다른 판매처 가격과 비교하는 기준이 된다.
  final bool purchased;

  Map<String, dynamic> toJson() => {
    'shop': shop,
    'price': price,
    'date': date,
    if (purchased) 'purchased': true,
  };

  factory PriceRecord.fromJson(Map<String, dynamic> json) => PriceRecord(
    shop: json['shop'] as String,
    price: (json['price'] as num).toInt(),
    date: json['date'] as String,
    purchased: json['purchased'] == true,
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

  /// 비교 기준: 가장 최근에 산 가격. 산 기록이 없으면 null.
  PriceRecord? lastPurchase() {
    PriceRecord? best;
    for (final r in records) {
      if (!r.purchased) continue;
      if (best == null || r.date.compareTo(best.date) >= 0) best = r;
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

/// 다른 판매처 가격 한 건.
class MarketPrice {
  const MarketPrice({
    required this.shop,
    required this.price,
    this.checkedDate,
  });

  final String shop;
  final int price;

  /// 사람이 쇼핑몰에서 직접 확인한 가격이면 그 날짜. 예시 가격이면 null.
  final String? checkedDate;
}

/// 다른 판매처 가격을 알려 주는 곳.
/// 지금은 쇼핑몰 공개 API를 쓸 수 없어 [ExamplePriceSource]가 임시 값을 만든다.
/// 실제 API(예: 네이버 쇼핑 검색)를 붙일 때 이 인터페이스만 구현해 바꾸면 된다.
abstract class PriceSource {
  const PriceSource();

  /// 화면에 '예시 가격' 안내를 띄울지.
  bool get isExample;

  /// 제품의 판매처별 가격. 알 수 없으면 빈 목록.
  List<MarketPrice> pricesFor(Product product);
}

/// 시연용 임시 가격. 처음 기록한 가격을 기준으로 판매처마다 -12%~+12% 사이 값을
/// 100원 단위로 만든다. 제품 이름과 판매처가 같으면 항상 같은 값이 나온다.
class ExamplePriceSource extends PriceSource {
  const ExamplePriceSource();

  @override
  bool get isExample => true;

  /// 웹(JavaScript)과 앱에서 같은 값이 나오도록, 중간값이 2^53을 넘지 않는 해시를 쓴다.
  static int _hash(String s) {
    var h = 7;
    for (final c in s.codeUnits) {
      h = (h * 31 + c) % 1000000007;
    }
    return h;
  }

  @override
  List<MarketPrice> pricesFor(Product product) {
    if (product.records.isEmpty) return const [];
    if (isDemoProduct(product.name)) {
      return [
        const MarketPrice(
          shop: demoCheckedShop,
          price: demoCheckedPrice,
          checkedDate: demoCheckedDate,
        ),
        for (final e in demoExamplePrices.entries)
          MarketPrice(shop: e.key, price: e.value),
      ]..sort((a, b) => a.price.compareTo(b.price));
    }
    final base = product.records.first.price;
    return [
      for (final shop in shopNames)
        MarketPrice(
          shop: shop,
          price:
              (((base * (88 + _hash('${product.name}|$shop') % 25)) / 100 / 100)
                          .round() *
                      100)
                  .clamp(100, 999999999),
        ),
    ]..sort((a, b) => a.price.compareTo(b.price));
  }
}

/// 판매처별 가격 목록의 한 줄: 내가 기록한 가격이거나, 기록이 없는 판매처의 예시 가격.
class ShopPrice {
  const ShopPrice({
    required this.shop,
    required this.price,
    this.date,
    this.isExample = false,
    this.purchased = false,
    this.checkedDate,
  });

  final String shop;
  final int price;
  final String? date;
  final bool isExample;
  final bool purchased;

  /// 쇼핑몰에서 직접 확인한 가격이면 확인한 날짜.
  final String? checkedDate;
}

/// 내 기록(판매처별 현재 가격)에, 기록하지 않은 판매처의 예시 가격을 더해 싼 순서로 돌려준다.
/// 같은 가격이면 내 기록이 앞선다.
List<ShopPrice> mergedPrices(Product product, PriceSource source) {
  final mine = [
    for (final r in product.currentPrices())
      ShopPrice(
        shop: r.shop,
        price: r.price,
        date: r.date,
        purchased: r.purchased,
      ),
  ];
  final recorded = {for (final m in mine) m.shop};
  final all = [
    ...mine,
    for (final m in source.pricesFor(product))
      if (!recorded.contains(m.shop))
        ShopPrice(
          shop: m.shop,
          price: m.price,
          isExample: source.isExample && m.checkedDate == null,
          checkedDate: m.checkedDate,
        ),
  ];
  // List.sort는 안정 정렬이 아니므로 동률일 때 순서를 직접 정한다.
  final order = {for (var i = 0; i < all.length; i++) all[i]: i};
  return all..sort((a, b) {
    final c = a.price.compareTo(b.price);
    return c != 0 ? c : order[a]!.compareTo(order[b]!);
  });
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
      for (final old in legacyStorageKeys) {
        if (prefs.containsKey(old)) await prefs.remove(old);
      }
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
    products.insert(0, Product(id: _nextId++, name: name, category: category));
    return _save();
  }

  Future<void> addRecord(int productId, PriceRecord record) {
    byId(productId)?.records.add(record);
    return _save();
  }

  /// 제품을 지우고, 되돌리기에 쓸 위치와 제품을 돌려준다.
  (int, Product)? removeProduct(int id) {
    final i = products.indexWhere((p) => p.id == id);
    if (i < 0) return null;
    final removed = products.removeAt(i);
    _save();
    return (i, removed);
  }

  Future<void> restoreProduct(int index, Product product) {
    products.insert(index.clamp(0, products.length), product);
    return _save();
  }

  /// 가격 기록 하나를 지우고 지운 기록을 돌려준다.
  PriceRecord? removeRecord(int productId, int index) {
    final p = byId(productId);
    if (p == null || index < 0 || index >= p.records.length) return null;
    final removed = p.records.removeAt(index);
    _save();
    return removed;
  }

  Future<void> restoreRecord(int productId, int index, PriceRecord record) {
    final p = byId(productId);
    if (p != null) p.records.insert(index.clamp(0, p.records.length), record);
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
      PriceRecord(shop: '쿠팡', price: 22900, date: ago(1), purchased: true),
      PriceRecord(shop: '올리브영', price: 27600, date: ago(3)),
      PriceRecord(shop: '네이버 쇼핑', price: 23800, date: ago(2)),
    ]);
    add('종근당건강 프로메가 오메가3', '영양제', [
      PriceRecord(shop: '올리브영', price: 20900, date: ago(4)),
      PriceRecord(shop: '쿠팡', price: 21500, date: ago(2), purchased: true),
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
const _tealDark = Color(0xFF0F766E);
const _tealSoft = Color(0xFFF0FDFA);
const _line = Color(0xFFE2E8F0);
const _ink = Color(0xFF0F172A);
const _muted = Color(0xFF64748B);
const _amber = Color(0xFFB45309);

class CareLensApp extends StatelessWidget {
  const CareLensApp({
    super.key,
    required this.store,
    this.launcher = defaultLauncher,
    this.priceSource = const ExamplePriceSource(),
  });

  final ProductStore store;
  final UrlLauncher launcher;
  final PriceSource priceSource;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CareLens',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: _teal, primary: _teal),
        scaffoldBackgroundColor: const Color(0xFFF8FAFC),
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.white,
          scrolledUnderElevation: 0,
          shape: Border(bottom: BorderSide(color: _line)),
        ),
        dialogTheme: DialogThemeData(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
        chipTheme: const ChipThemeData(
          showCheckmark: false,
          side: BorderSide(color: _line),
        ),
        snackBarTheme: const SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
        ),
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
      home: HomePage(
        store: store,
        launcher: launcher,
        priceSource: priceSource,
      ),
    );
  }
}

/// 쇼핑몰을 열고, 열지 못하면 안내한다.
Future<void> openShop(
  BuildContext context,
  UrlLauncher launcher,
  String shop,
  String name,
) async {
  final messenger = ScaffoldMessenger.of(context);
  var ok = false;
  try {
    ok = await launcher(shopUrl(shop, name));
  } on Object {
    ok = false;
  }
  if (!ok) {
    messenger.showSnackBar(
      SnackBar(content: Text('$shop 페이지를 열지 못했어요. 잠시 후 다시 시도해 주세요.')),
    );
  }
}

Color _categoryColor(String category) =>
    category == '영양제' ? const Color(0xFF047857) : const Color(0xFFDB2777);

IconData _categoryIcon(String category) => category == '영양제'
    ? Icons.medication_outlined
    : Icons.face_retouching_natural;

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

class CategoryAvatar extends StatelessWidget {
  const CategoryAvatar(this.category, {super.key, this.size = 44});

  final String category;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = _categoryColor(category);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      child: Icon(_categoryIcon(category), color: c, size: size * 0.52),
    );
  }
}

class Logo extends StatelessWidget {
  const Logo(this.title, {super.key, this.showIcon = true});

  final String title;
  final bool showIcon;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showIcon) ...[
          const Icon(Icons.center_focus_strong_rounded, color: _teal, size: 22),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(
            title,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: _teal,
              fontWeight: FontWeight.w800,
              fontSize: 20,
            ),
          ),
        ),
      ],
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
            style: TextButton.styleFrom(foregroundColor: Colors.red.shade600),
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
            foregroundColor: _muted,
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

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.store,
    required this.launcher,
    this.priceSource = const ExamplePriceSource(),
  });

  final ProductStore store;
  final UrlLauncher launcher;
  final PriceSource priceSource;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _search = TextEditingController();
  String? _filter; // null = 전체

  ProductStore get store => widget.store;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _addProduct(BuildContext context) async {
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (_) => const AddProductDialog(),
    );
    if (result == null) return;
    await store.addProduct(result.$1, result.$2);
    // 새 제품이 필터에 가려지지 않게 한다.
    if (mounted) {
      setState(() {
        _filter = null;
        _search.clear();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Logo('CareLens'),
        actions: [HeaderActions(store: store)],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('addProductButton'),
        onPressed: () => _addProduct(context),
        backgroundColor: _teal,
        foregroundColor: Colors.white,
        label: const Text(
          '+ 제품 추가',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge([store, _search]),
        builder: (context, _) {
          if (store.products.isEmpty) return const EmptyGuide();

          final q = _search.text.trim().toLowerCase();
          final shown = store.products
              .where(
                (p) =>
                    (_filter == null || p.category == _filter) &&
                    (q.isEmpty || p.name.toLowerCase().contains(q)),
              )
              .toList();
          final recordCount = store.products.fold<int>(
            0,
            (sum, p) => sum + p.records.length,
          );

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
            children: [
              Text(
                '제품 ${store.products.length}개 · 가격 기록 $recordCount건',
                style: const TextStyle(color: _muted, fontSize: 13),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('searchField'),
                controller: _search,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '제품 이름 검색',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '지우기',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: _search.clear,
                        ),
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: _line),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: _line),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: [
                  for (final c in [null, ...categories])
                    ChoiceChip(
                      key: Key('filter_${c ?? '전체'}'),
                      label: Text(
                        '${c ?? '전체'} ${c == null ? store.products.length : store.products.where((p) => p.category == c).length}',
                      ),
                      selected: _filter == c,
                      onSelected: (_) => setState(() => _filter = c),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (shown.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(
                    child: Text(
                      '조건에 맞는 제품이 없어요',
                      style: TextStyle(color: _muted),
                    ),
                  ),
                ),
              for (final p in shown)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: ProductCard(
                    product: p,
                    priceSource: widget.priceSource,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => DetailPage(
                          store: store,
                          productId: p.id,
                          launcher: widget.launcher,
                          priceSource: widget.priceSource,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// 제품이 없을 때: 앱을 쓰는 순서(핵심 가치)를 안내한다.
class EmptyGuide extends StatelessWidget {
  const EmptyGuide({super.key});

  @override
  Widget build(BuildContext context) {
    const steps = [
      (Icons.add_box_outlined, '제품 추가', '자주 사는 화장품·영양제를 모아 두세요'),
      (Icons.edit_note, '가격 기록', '쇼핑몰에서 본 가격을 판매처별로 적어요'),
      (Icons.open_in_new, '최저가로 바로가기', '가장 싼 곳을 확인하고 바로 이동해요'),
    ];
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 96),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: _tealSoft,
                borderRadius: BorderRadius.circular(24),
              ),
              child: const Icon(
                Icons.center_focus_strong_rounded,
                color: _teal,
                size: 36,
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              '제품을 추가해 주세요',
              style: TextStyle(
                color: _ink,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 24),
            for (var i = 0; i < steps.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: _tealSoft,
                      child: Icon(steps[i].$1, color: _teal, size: 18),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${i + 1}. ${steps[i].$2}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          Text(
                            steps[i].$3,
                            style: const TextStyle(color: _muted, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class ProductCard extends StatelessWidget {
  const ProductCard({
    super.key,
    required this.product,
    required this.onTap,
    this.priceSource = const ExamplePriceSource(),
  });

  final Product product;
  final VoidCallback onTap;
  final PriceSource priceSource;

  @override
  Widget build(BuildContext context) {
    final current = mergedPrices(product, priceSource);
    final low = current.isEmpty ? null : current.first;
    final saving = current.length < 2 ? 0 : current.last.price - low!.price;
    return Card(
      key: Key('product_${product.id}'),
      margin: EdgeInsets.zero,
      elevation: 0,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: _line),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              CategoryAvatar(product.category),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CategoryBadge(product.category),
                        if (current.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Text(
                            '판매처 ${current.length}곳',
                            style: const TextStyle(color: _muted, fontSize: 12),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      product.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: _ink,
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
                                color: _tealDark,
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                              ),
                            ),
                            TextSpan(
                              text:
                                  ' · ${low.shop}${low.isExample ? ' (예시)' : ''}',
                            ),
                          ],
                        ),
                      ),
                    if (saving > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '비싼 곳보다 ${formatWon(saving)} 아껴요',
                          style: const TextStyle(
                            color: _tealDark,
                            fontSize: 12,
                          ),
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
                  avatar: Icon(_categoryIcon(c), size: 18),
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
    this.priceSource = const ExamplePriceSource(),
  });

  final ProductStore store;
  final int productId;
  final UrlLauncher launcher;
  final PriceSource priceSource;

  Future<void> _addPrice(BuildContext context) async {
    final record = await showDialog<PriceRecord>(
      context: context,
      builder: (_) => const AddPriceDialog(),
    );
    if (record != null) await store.addRecord(productId, record);
  }

  void _deleteProduct(BuildContext context) {
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    final removed = store.removeProduct(productId);
    if (removed == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('"${removed.$2.name}"을(를) 지웠어요'),
          action: SnackBarAction(
            label: '되돌리기',
            onPressed: () => store.restoreProduct(removed.$1, removed.$2),
          ),
        ),
      );
  }

  void _deleteRecord(BuildContext context, int index) {
    final removed = store.removeRecord(productId, index);
    if (removed == null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('${removed.shop} ${formatWon(removed.price)} 기록을 지웠어요'),
          action: SnackBarAction(
            label: '되돌리기',
            onPressed: () => store.restoreRecord(productId, index, removed),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Logo('가격 확인', showIcon: false),
        actions: [
          IconButton(
            key: const Key('deleteProductButton'),
            tooltip: '제품 삭제',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.delete_outline, color: _muted),
            onPressed: () => _deleteProduct(context),
          ),
          HeaderActions(store: store),
        ],
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final p = store.byId(productId);
          if (p == null) return const SizedBox.shrink();
          final prices = mergedPrices(p, priceSource);
          final lowPrice = prices.isEmpty ? null : prices.first.price;
          final mine = p.lastPurchase();
          final history =
              [for (var i = 0; i < p.records.length; i++) (i, p.records[i])]
                ..sort((a, b) {
                  final c = b.$2.date.compareTo(a.$2.date);
                  return c != 0 ? c : b.$1.compareTo(a.$1);
                });

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
            children: [
              Row(
                children: [
                  CategoryAvatar(p.category, size: 40),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CategoryBadge(p.category),
                        const SizedBox(height: 4),
                        Text(
                          p.name,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            color: _ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              PurchaseSummary(purchase: mine, prices: prices),
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('goLowestButton'),
                style: FilledButton.styleFrom(
                  backgroundColor: _teal,
                  minimumSize: const Size.fromHeight(52),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                onPressed: prices.isEmpty
                    ? null
                    : () => openShop(
                        context,
                        launcher,
                        prices.first.shop,
                        p.name,
                      ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.open_in_new, size: 18),
                    SizedBox(width: 8),
                    Text('최저가 판매처로 바로가기'),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                key: const Key('addPriceButton'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  foregroundColor: _teal,
                  side: const BorderSide(color: _teal),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                onPressed: () => _addPrice(context),
                child: const Text('+ 가격 기록하기'),
              ),
              const SizedBox(height: 28),
              const SectionTitle('판매처별 가격'),
              if (prices.isEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 40),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _line),
                  ),
                  child: const Text(
                    '아직 기록된 가격이 없어요',
                    style: TextStyle(color: Colors.black45),
                  ),
                ),
              for (final r in prices)
                ShopTile(
                  item: r,
                  isLowest: r.price == lowPrice,
                  purchasePrice: mine?.price,
                  diff: r.price - (lowPrice ?? r.price),
                  onGo: () => openShop(context, launcher, r.shop, p.name),
                ),
              if (prices.any((r) => r.isExample))
                const Text(
                  '예시 가격: 쇼핑몰 공개 API를 쓸 수 없어 시연용으로 임시로 채운 값이에요.',
                  key: Key('exampleNotice'),
                  style: TextStyle(color: _amber, fontSize: 12),
                ),
              if (history.isNotEmpty) ...[
                const SizedBox(height: 24),
                SectionTitle('전체 기록 ${history.length}건'),
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _line),
                  ),
                  child: Column(
                    children: [
                      for (var k = 0; k < history.length; k++) ...[
                        if (k > 0) const Divider(height: 1, color: _line),
                        HistoryRow(
                          key: Key('history_${history[k].$1}'),
                          record: history[k].$2,
                          onDelete: () => _deleteRecord(context, history[k].$1),
                          deleteKey: Key('deleteRecord_${history[k].$1}'),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 24),
              const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.info_outline, size: 14, color: Colors.black45),
                  SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      priceNotice,
                      style: TextStyle(color: Colors.black45, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: const TextStyle(fontWeight: FontWeight.bold, color: _ink),
      ),
    );
  }
}

/// 상세 화면 맨 위: 내가 산 가격과, 지금 더 싸게 살 수 있는지.
class PurchaseSummary extends StatelessWidget {
  const PurchaseSummary({
    super.key,
    required this.purchase,
    required this.prices,
  });

  final PriceRecord? purchase;

  /// 싼 순서로 정렬된 판매처별 가격(내 기록 + 예시).
  final List<ShopPrice> prices;

  @override
  Widget build(BuildContext context) {
    final decoration = BoxDecoration(
      color: _tealSoft,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: _teal.withValues(alpha: 0.25)),
    );
    final mine = purchase;
    if (mine == null) {
      return Container(
        key: const Key('purchaseSummary'),
        padding: const EdgeInsets.all(16),
        decoration: decoration,
        child: const Row(
          children: [
            Icon(Icons.shopping_bag_outlined, color: _teal),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                '가격을 기록할 때 "내가 산 가격이에요"를 체크하면, '
                '판매처별 가격과 비교해 드려요.',
                style: TextStyle(color: _tealDark),
              ),
            ),
          ],
        ),
      );
    }
    final low = prices.isEmpty ? null : prices.first;
    final gap = low == null ? 0 : mine.price - low.price;
    return Container(
      key: const Key('purchaseSummary'),
      padding: const EdgeInsets.all(16),
      decoration: decoration,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '내가 산 가격',
            style: TextStyle(
              color: _tealDark,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Text(
                  '${mine.shop} · ${mine.date}',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: _ink,
                  ),
                ),
              ),
              Text(
                formatWon(mine.price),
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: _tealDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            gap > 0
                ? '지금 ${low!.shop}${low.isExample ? '(예시)' : ''}에서 '
                      '${formatWon(gap)} 더 싸게 살 수 있어요'
                : '다른 판매처보다 싸게 샀어요',
            key: const Key('purchaseVerdict'),
            style: TextStyle(
              color: gap > 0 ? Colors.red.shade400 : _tealDark,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class ShopTile extends StatelessWidget {
  const ShopTile({
    super.key,
    required this.item,
    required this.isLowest,
    required this.onGo,
    this.diff = 0,
    this.purchasePrice,
  });

  final ShopPrice item;
  final bool isLowest;
  final VoidCallback onGo;

  /// 최저가보다 얼마나 비싼지(원). 산 가격이 없을 때 보여 준다.
  final int diff;

  /// 내가 산 가격. 있으면 이 가격과 비교한다.
  final int? purchasePrice;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: Key('shop_${item.shop}'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isLowest ? _tealSoft : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isLowest ? _teal : _line,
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
                        item.shop,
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
                    if (item.isExample) ...[
                      const SizedBox(width: 6),
                      const SmallTag('예시', color: _amber),
                    ],
                    if (item.checkedDate != null) ...[
                      const SizedBox(width: 6),
                      const SmallTag('판매가 확인'),
                    ],
                    if (item.purchased) ...[
                      const SizedBox(width: 6),
                      const SmallTag('구매'),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      formatWon(item.price),
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: isLowest ? _tealDark : _ink,
                      ),
                    ),
                    if (_compare() case (final text, final color)) ...[
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          text,
                          style: TextStyle(color: color, fontSize: 12),
                        ),
                      ),
                    ],
                  ],
                ),
                Text(
                  item.date != null
                      ? '${item.date} 기록'
                      : item.checkedDate != null
                      ? '${item.checkedDate} 쇼핑몰에서 확인한 가격'
                      : '예시 가격',
                  style: const TextStyle(color: Colors.black45, fontSize: 12),
                ),
              ],
            ),
          ),
          FilledButton.tonal(
            key: Key('go_${item.shop}'),
            onPressed: onGo,
            child: const Text('바로가기'),
          ),
        ],
      ),
    );
  }
}

extension on ShopTile {
  /// 가격 옆에 붙는 비교 문구. 산 가격이 있으면 산 가격과, 없으면 최저가와 비교한다.
  (String, Color)? _compare() {
    final mine = purchasePrice;
    if (mine == null) {
      return diff > 0 ? ('+${formatWon(diff)}', Colors.red.shade400) : null;
    }
    if (item.purchased && item.price == mine) return null;
    final d = item.price - mine;
    if (d < 0) return ('${formatWon(-d)} 더 싸요', _tealDark);
    if (d > 0) return ('${formatWon(d)} 더 비싸요', Colors.red.shade400);
    return ('산 가격과 같아요', _muted);
  }
}

class HistoryRow extends StatelessWidget {
  const HistoryRow({
    super.key,
    required this.record,
    required this.onDelete,
    required this.deleteKey,
  });

  final PriceRecord record;
  final VoidCallback onDelete;
  final Key deleteKey;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 14, right: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '${record.date} · ${record.shop} · ${formatWon(record.price)}',
              style: const TextStyle(color: Colors.black54),
            ),
          ),
          if (record.purchased) const SmallTag('구매'),
          IconButton(
            key: deleteKey,
            tooltip: '기록 삭제',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close, size: 18, color: Colors.black38),
            onPressed: onDelete,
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
  bool _purchased = false;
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
      PriceRecord(
        shop: shop,
        price: price,
        date: dateString(_date),
        purchased: _purchased,
      ),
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
            runSpacing: 4,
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
            inputFormatters: const [ThousandsFormatter()],
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            decoration: const InputDecoration(
              labelText: '가격',
              hintText: '예: 18,900',
              suffixText: '원',
            ),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(Icons.event, size: 18, color: _muted),
              const SizedBox(width: 6),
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
          CheckboxListTile(
            key: const Key('purchasedCheck'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            value: _purchased,
            onChanged: (v) => setState(() => _purchased = v ?? false),
            title: const Text('내가 산 가격이에요'),
            subtitle: const Text('다른 판매처 가격과 비교하는 기준이 돼요'),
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

class SmallTag extends StatelessWidget {
  const SmallTag(this.text, {super.key, this.color = _teal});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}
