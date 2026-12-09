import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

void main() {
  runApp(const CareLensApp());
}

const Color tealColor = Color(0xFF0F9D8A);
const Color redColor = Color(0xFFE5484D);
const Color greenColor = Color(0xFF12A150);
const Color inkColor = Color(0xFF191F28);
const Color backgroundColor = Color(0xFFF4F6F8);
const Color cardColor = Colors.white;
const Color borderColor = Color(0xFFE8ECEF);
const Color mutedTextColor = Color(0xFF8B95A1);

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

String? _blankToNull(String? value) {
  final trimmed = value?.trim();
  return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}

class Product {
  Product({
    required this.name,
    required this.category,
    this.imageUrl,
    List<PriceRecord>? records,
  }) : records = records ?? <PriceRecord>[];

  /// Creates a [Product] and its [records] from a decoded JSON map.
  factory Product.fromJson(Map<String, Object?> json) {
    final rawRecords = json['records'] as List<Object?>? ?? const [];
    return Product(
      name: json['name']! as String,
      category: json['category']! as String,
      imageUrl: _blankToNull(json['image'] as String?),
      records: [
        for (final item in rawRecords)
          PriceRecord.fromJson(item! as Map<String, Object?>),
      ],
    );
  }

  final String name;
  final String category;

  /// Optional product photo address (`http://` or `https://`).
  final String? imageUrl;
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
    if (imageUrl != null) 'image': imageUrl,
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
    color: cardColor,
    borderRadius: BorderRadius.circular(18),
    border: Border.all(color: border, width: width),
    boxShadow: const [
      BoxShadow(color: Color(0x0D000000), blurRadius: 12, offset: Offset(0, 3)),
    ],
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
({String? url, String? error}) _parseOptionalHttpUrl(
  String raw, {
  String label = '상품 주소',
}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return (url: null, error: null);

  final lower = trimmed.toLowerCase();
  if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
    return (url: null, error: '$label는 http:// 또는 https://로 시작해야 합니다');
  }

  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    return (url: null, error: '올바른 $label를 입력해 주세요');
  }

  return (url: trimmed, error: null);
}

/// Shopping sites whose search pages can be opened for a product name.
final List<({String label, Uri Function(String query) build})> shopSearchSites =
    [
      (
        label: '올리브영',
        build: (query) => Uri.https(
          'www.oliveyoung.co.kr',
          '/store/search/getSearchMain.do',
          {'query': query},
        ),
      ),
      (
        label: '쿠팡',
        build: (query) =>
            Uri.https('www.coupang.com', '/np/search', {'q': query}),
      ),
      (
        label: '아이허브',
        build: (query) => Uri.https('kr.iherb.com', '/search', {'kw': query}),
      ),
    ];

/// Card with buttons that open each shopping site's search page for [query].
class ShopSearchCard extends StatelessWidget {
  const ShopSearchCard({super.key, required this.query, this.urlLauncher});

  final String query;
  final UrlLauncher? urlLauncher;

  Future<void> _open(BuildContext context, String label, Uri uri) async {
    final messenger = ScaffoldMessenger.of(context);
    final launcher = urlLauncher ?? _defaultLaunchUrl;
    var launched = false;
    try {
      launched = await launcher(uri);
    } catch (_) {
      launched = false;
    }
    if (!launched) {
      messenger.showSnackBar(
        SnackBar(content: Text('$label 검색 페이지를 열 수 없습니다')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '사이트에서 가격 확인',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final site in shopSearchSites)
                OutlinedButton(
                  key: Key('search_${site.label}'),
                  onPressed: () =>
                      unawaited(_open(context, site.label, site.build(query))),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SiteBadge(site: site.label, compact: true),
                      const SizedBox(width: 6),
                      Text(site.label),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One shopping site's example price for a [CatalogProduct].
class ShopOffer {
  const ShopOffer(this.site, this.price, {this.originalPrice, this.url});

  final String site;
  final int price;

  /// Price before a discount, shown struck through when present.
  final int? originalPrice;

  /// Address of the exact product page on [site], when it is known.
  ///
  /// Without it the site's search page is opened instead.
  final String? url;
}

/// A real product sold on one or more shopping sites.
class CatalogProduct {
  const CatalogProduct({
    this.id,
    required this.brand,
    required this.name,
    required this.offers,
    this.imageUrl,
    this.real = false,
  });

  /// Short id used as the photo file name: `assets/products/<id>.jpg`.
  final String? id;
  final String brand;
  final String name;
  final List<ShopOffer> offers;

  /// True for a real product on sale. Its price is only a rough reference.
  final bool real;

  /// Name with brand for real products, so a site search finds exactly it.
  String get displayName => real ? '$brand $name' : name;

  /// Optional product photo address; a drawn placeholder is used when null.
  final String? imageUrl;

  ShopOffer get lowestOffer {
    var best = offers.first;
    for (final offer in offers) {
      if (offer.price < best.price) best = offer;
    }
    return best;
  }
}

/// A product type (for example omega-3 or toner) with example products.
class CatalogCategory {
  const CatalogCategory({
    required this.name,
    required this.group,
    required this.products,
  });

  final String name;
  final String group;
  final List<CatalogProduct> products;
}

const List<String> catalogGroups = ['영양제', '화장품'];

/// Date the listed prices were checked on the shop pages.
const String priceCheckedDate = '2026-12-09';

/// Real products only. Prices were read from the shop pages on
/// [priceCheckedDate] and change over time, so they are references.
const List<CatalogCategory> catalogCategories = [
  CatalogCategory(
    name: '오메가3',
    group: '영양제',
    products: [
      CatalogProduct(
        id: 'omega3_1',
        brand: '종근당건강',
        name: '프로메가 알티지 오메가3 듀얼 60캡슐',
        real: true,
        offers: [ShopOffer('올리브영', 20900, url: 'https://www.oliveyoung.co.kr/store/goods/getGoodsDetail.do?goodsNo=A000000158544')],
      ),
    ],
  ),
  CatalogCategory(
    name: '마그네슘',
    group: '영양제',
    products: [
      CatalogProduct(
        id: 'mag_1',
        brand: '닥터스베스트',
        name: '고흡수 마그네슘 240정(1정당 100mg)',
        real: true,
        offers: [ShopOffer('아이허브', 24095, url: 'https://kr.iherb.com/pr/doctor-s-best-high-absorption-magnesium-240-tablets-100-mg-per-tablet/16567')],
      ),
      CatalogProduct(
        id: 'mag_2',
        brand: '나우푸드',
        name: '마그네슘시트레이트 250정(1정당 200mg)',
        real: true,
        offers: [ShopOffer('아이허브', 33922, url: 'https://kr.iherb.com/pr/now-foods-magnesium-citrate-250-tablets-200-mg-per-tablet/691')],
      ),
    ],
  ),
  CatalogCategory(
    name: '비타민D',
    group: '영양제',
    products: [
      CatalogProduct(
        id: 'vitd_1',
        brand: '나우푸드',
        name: '비타민D-3 5,000IU 소프트젤 120정',
        real: true,
        offers: [ShopOffer('아이허브', 9704, url: 'https://kr.iherb.com/pr/now-foods-vitamin-d-3-high-potency-5-000-iu-120-softgels/10421')],
      ),
      CatalogProduct(
        id: 'vitd_2',
        brand: '솔가',
        name: '비타민 D3 1000IU 90정(3개월분)',
        real: true,
        offers: [ShopOffer('올리브영', 32200, originalPrice: 46000, url: 'https://www.oliveyoung.co.kr/store/goods/getGoodsDetail.do?goodsNo=A000000104417')],
      ),
    ],
  ),
  CatalogCategory(
    name: '비타민 C',
    group: '영양제',
    products: [
      CatalogProduct(
        id: 'vitc_2',
        brand: '나우푸드',
        name: 'C-1000 로즈힙 100정',
        real: true,
        offers: [ShopOffer('아이허브', 11717, url: 'https://kr.iherb.com/pr/now-foods-c-1000-with-rose-hips-100-tablets/39672')],
      ),
    ],
  ),
  CatalogCategory(
    name: '비타민B',
    group: '영양제',
    products: [
      CatalogProduct(
        id: 'vb_1',
        brand: '나우푸드',
        name: '비타민B-50 250캡슐',
        real: true,
        offers: [ShopOffer('아이허브', 34068, url: 'https://kr.iherb.com/pr/now-foods-b-50-250-veg-capsules/410')],
      ),
    ],
  ),
  CatalogCategory(
    name: '유산균',
    group: '영양제',
    products: [
      CatalogProduct(
        id: 'pro_2',
        brand: '캘리포니아골드뉴트리션',
        name: '락토비프 30 프로바이오틱스 300억 60캡슐',
        real: true,
        offers: [ShopOffer('아이허브', 24807, originalPrice: 31803, url: 'https://kr.iherb.com/pr/california-gold-nutrition-lactobif-30-probiotics-30-billion-cfu-60-veggie-capsules/64009')],
      ),
    ],
  ),
  CatalogCategory(
    name: '루테인',
    group: '영양제',
    products: [
      CatalogProduct(
        id: 'lut_2',
        brand: '닥터스베스트',
        name: '루테인 루테맥스 2020 60정',
        real: true,
        offers: [ShopOffer('아이허브', 16203, url: 'https://kr.iherb.com/pr/doctor-s-best-lutein-lutemax-2020-60-softgels/63505')],
      ),
    ],
  ),
  CatalogCategory(
    name: '밀크씨슬',
    group: '영양제',
    products: [
      CatalogProduct(
        id: 'milk_1',
        brand: '나우푸드',
        name: '밀크씨슬 추출물 300mg 200캡슐',
        real: true,
        offers: [ShopOffer('아이허브', 32912, url: 'https://kr.iherb.com/pr/now-foods-milk-thistle-extract-300-mg-200-veg-capsules/13870')],
      ),
    ],
  ),
  CatalogCategory(
    name: '칼슘',
    group: '영양제',
    products: [
      CatalogProduct(
        id: 'cal_2',
        brand: '나우푸드',
        name: '칼슘 & 마그네슘 250정',
        real: true,
        offers: [ShopOffer('아이허브', 17653, url: 'https://kr.iherb.com/pr/now-foods-calcium-magnesium-250-tablets/453')],
      ),
    ],
  ),
  CatalogCategory(
    name: '코엔자임Q10',
    group: '영양제',
    products: [
      CatalogProduct(
        id: 'q10_1',
        brand: '닥터스베스트',
        name: '고흡수 CoQ10 100mg 120정',
        real: true,
        offers: [ShopOffer('아이허브', 26225, url: 'https://kr.iherb.com/pr/doctor-s-best-high-absorption-coq10-with-bioperine-100-mg-120-softgels/10930')],
      ),
    ],
  ),
  CatalogCategory(
    name: '글루코사민',
    group: '영양제',
    products: [
      CatalogProduct(
        id: 'glu_1',
        brand: '닥터스베스트',
        name: '글루코사민 콘드로이틴 MSM 240캡슐',
        real: true,
        offers: [ShopOffer('아이허브', 40509, url: 'https://kr.iherb.com/pr/doctor-s-best-glucosamine-chondroitin-msm-with-optimsm-240-veggie-capsules/23')],
      ),
      CatalogProduct(
        id: 'glu_2',
        brand: '나우푸드',
        name: '글루코사민 & 콘드로이틴 240캡슐',
        real: true,
        offers: [ShopOffer('아이허브', 48147, url: 'https://kr.iherb.com/pr/now-foods-glucosamine-chondroitin-240-capsules/568')],
      ),
    ],
  ),
  CatalogCategory(
    name: '토너',
    group: '화장품',
    products: [
      CatalogProduct(
        id: 'ton_1',
        brand: '라운드랩',
        name: '1025 독도 토너 200ml',
        real: true,
        offers: [ShopOffer('올리브영', 13500, originalPrice: 15000, url: 'https://www.oliveyoung.co.kr/store/G.do?goodsNo=A000000132162'), ShopOffer('아이허브', 19464, url: 'https://kr.iherb.com/c/round-lab')],
      ),
      CatalogProduct(
        id: 'ton_2',
        brand: '아누아',
        name: '어성초 77 수딩 토너 500ml',
        real: true,
        offers: [ShopOffer('올리브영', 26500, originalPrice: 45000, url: 'https://www.oliveyoung.co.kr/store/goods/getGoodsDetail.do?goodsNo=A000000148391'), ShopOffer('아이허브', 35538, originalPrice: 44422, url: 'https://kr.iherb.com/pr/anua-heartleaf-77-soothing-toner-16-9-fl-oz-500-ml/131867')],
      ),
    ],
  ),
  CatalogCategory(
    name: '에센스',
    group: '화장품',
    products: [
      CatalogProduct(
        id: 'ess_1',
        brand: '코스알엑스',
        name: '어드밴스드 스네일 96 뮤신 파워 에센스 100ml',
        real: true,
        offers: [ShopOffer('올리브영', 19660, originalPrice: 23000, url: 'https://www.oliveyoung.co.kr/store/goods/getGoodsDetail.do?goodsNo=A000000103391'), ShopOffer('아이허브', 19595, url: 'https://kr.iherb.com/pr/cosrx-advanced-snail-96-mucin-power-essence-3-38-fl-oz-100-ml/77208')],
      ),
    ],
  ),
  CatalogCategory(
    name: '앰플',
    group: '화장품',
    products: [
      CatalogProduct(
        id: 'am_1',
        brand: '스킨1004',
        name: '마다가스카르 센텔라 앰플 55ml',
        real: true,
        offers: [ShopOffer('올리브영', 18000, url: 'https://www.oliveyoung.co.kr/store/goods/getGoodsDetail.do?goodsNo=A000000161581'), ShopOffer('아이허브', 18109, url: 'https://kr.iherb.com/pr/skin1004-madagascar-centella-ampoule-1-85-fl-oz-55-ml/104715')],
      ),
    ],
  ),
  CatalogCategory(
    name: '크림',
    group: '화장품',
    products: [
      CatalogProduct(
        id: 'cr_1',
        brand: '닥터지',
        name: '레드 블레미쉬 클리어 수딩 크림 EX 70ml',
        real: true,
        offers: [ShopOffer('올리브영', 27600, originalPrice: 38000, url: 'https://www.oliveyoung.co.kr/store/goods/getGoodsDetail.do?goodsNo=A000000251651')],
      ),
    ],
  ),
  CatalogCategory(
    name: '선크림',
    group: '화장품',
    products: [
      CatalogProduct(
        id: 'sun_1',
        brand: '라운드랩',
        name: '자작나무 수분 선크림 50ml',
        real: true,
        offers: [ShopOffer('올리브영', 17500, originalPrice: 25000, url: 'https://www.oliveyoung.co.kr/store/goods/getGoodsDetail.do?goodsNo=A000000149135'), ShopOffer('아이허브', 34634, url: 'https://kr.iherb.com/r/round-lab-birch-juice-moisturizing-uvlock-sunscreen-spf-45-1-69-fl-oz-50-ml/146043')],
      ),
      CatalogProduct(
        id: 'sun_2',
        brand: '조선미녀',
        name: '맑은쌀 선크림 50ml',
        real: true,
        offers: [ShopOffer('올리브영', 15000, originalPrice: 18000, url: 'https://www.oliveyoung.co.kr/store/goods/getGoodsDetail.do?goodsNo=A000000188610'), ShopOffer('아이허브', 22274, url: 'https://kr.iherb.com/pr/beauty-of-joseon-relief-sun-rice-probiotics-spf-50-pa-50-ml/114686')],
      ),
    ],
  ),
  CatalogCategory(
    name: '클렌징',
    group: '화장품',
    products: [
      CatalogProduct(
        id: 'cl_2',
        brand: '바닐라코',
        name: '클린잇제로 오리지널 클렌징밤 100ml',
        real: true,
        offers: [ShopOffer('올리브영', 14800, originalPrice: 20000, url: 'https://www.oliveyoung.co.kr/store/goods/getGoodsDetail.do?goodsNo=A000000202675')],
      ),
    ],
  ),
  CatalogCategory(
    name: '마스크팩',
    group: '화장품',
    products: [
      CatalogProduct(
        id: 'mk_1',
        brand: '메디힐',
        name: '에센셜 마스크팩 10매',
        real: true,
        offers: [ShopOffer('올리브영', 10000, originalPrice: 20000, url: 'https://www.oliveyoung.co.kr/store/goods/getGoodsDetail.do?goodsNo=A000000160736')],
      ),
    ],
  ),
  CatalogCategory(
    name: '립케어',
    group: '화장품',
    products: [
      CatalogProduct(
        id: 'lip_1',
        brand: '라네즈',
        name: '립 슬리핑 마스크 20g',
        real: true,
        offers: [ShopOffer('올리브영', 15400, originalPrice: 22000, url: 'https://www.oliveyoung.co.kr/store/goods/getGoodsDetail.do?goodsNo=A000001005046')],
      ),
    ],
  ),
  CatalogCategory(
    name: '틴트',
    group: '화장품',
    products: [
      CatalogProduct(
        id: 'ti_1',
        brand: '롬앤',
        name: '더 쥬시 래스팅 틴트',
        real: true,
        offers: [ShopOffer('올리브영', 9900, originalPrice: 13000, url: 'https://www.oliveyoung.co.kr/store/goods/getGoodsDetail.do?goodsNo=A000000241210')],
      ),
    ],
  ),
];

/// Guesses whether a typed name is a supplement or a cosmetic.
String guessGroup(String name) {
  const supplementWords = [
    '비타민', '오메가', '유산균', '프로바이오', '캡슐', '마그네슘', '칼슘', '루테인',
    '콜라겐', '홍삼', '밀크씨슬', '아연', '철분', '영양', '코엔자임', '글루코사민',
    '정제', '스틱', '츄어블',
  ];
  for (final word in supplementWords) {
    if (name.contains(word)) return '영양제';
  }
  return '화장품';
}

/// Remembers which catalog products the person looked at most recently.
class RecentViewed {
  static const String _storageKey = 'carelens_recent_v1';
  static const int maxItems = 10;

  static final ValueNotifier<List<String>> keys =
      ValueNotifier<List<String>>(const []);

  static String keyOf(CatalogCategory category, CatalogProduct product) =>
      '${category.name}|${product.name}';

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      keys.value = prefs.getStringList(_storageKey) ?? const [];
    } catch (_) {
      keys.value = const [];
    }
  }

  static Future<void> add(
    CatalogCategory category,
    CatalogProduct product,
  ) async {
    final key = keyOf(category, product);
    keys.value = [
      key,
      for (final existing in keys.value)
        if (existing != key) existing,
    ].take(maxItems).toList();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_storageKey, keys.value);
    } catch (_) {
      // Ignore storage errors so the UI remains usable.
    }
  }

  static ({CatalogProduct product, CatalogCategory category})? find(
    String key,
  ) {
    for (final category in catalogCategories) {
      for (final product in category.products) {
        if (keyOf(category, product) == key) {
          return (product: product, category: category);
        }
      }
    }
    return null;
  }
}

/// Bottom-tab shell with the catalog home and the profile of my products.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, this.urlLauncher});

  final UrlLauncher? urlLauncher;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    unawaited(RecentViewed.load());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          CatalogHomePage(urlLauncher: widget.urlLauncher),
          ProductListPage(urlLauncher: widget.urlLauncher),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (value) => setState(() => _index = value),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: '홈',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: '내 프로필',
          ),
        ],
      ),
    );
  }
}

/// Home screen: switch between supplements and cosmetics, pick a category.
class CatalogHomePage extends StatefulWidget {
  const CatalogHomePage({super.key, this.urlLauncher});

  final UrlLauncher? urlLauncher;

  @override
  State<CatalogHomePage> createState() => _CatalogHomePageState();
}

class _CatalogHomePageState extends State<CatalogHomePage> {
  final TextEditingController _searchController = TextEditingController();
  String _group = catalogGroups.first;
  String _query = '';
  final ScrollController _dealsController = ScrollController();

  @override
  void dispose() {
    _searchController.dispose();
    _dealsController.dispose();
    super.dispose();
  }

  void _openItem(CatalogProduct product, CatalogCategory category) {
    unawaited(RecentViewed.add(category, product));
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CatalogItemPage(
          product: product,
          category: category,
          urlLauncher: widget.urlLauncher,
        ),
      ),
    );
  }

  void _openCategory(CatalogCategory category) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CategoryPage(
          category: category,
          urlLauncher: widget.urlLauncher,
        ),
      ),
    );
  }

  Widget _buildBanner() {
    final color = groupColor(_group);
    final totalProducts = catalogCategories.fold<int>(
      0,
      (sum, category) => sum + category.products.length,
    );
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [color, Color.lerp(color, Colors.white, 0.35)!],
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '오늘은 어디가\n제일 쌀까요?',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    height: 1.25,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '올리브영 · 아이허브 가격을 한눈에\n실제 제품 $totalProducts개',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Container(
            width: 64,
            height: 64,
            decoration: const BoxDecoration(
              color: Colors.white24,
              shape: BoxShape.circle,
            ),
            child: Icon(
              _group == '화장품' ? Icons.spa_outlined : Icons.medication_outlined,
              color: Colors.white,
              size: 34,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchField() {
    return TextField(
      key: const Key('searchField'),
      controller: _searchController,
      onChanged: (value) => setState(() => _query = value.trim()),
      decoration: InputDecoration(
        hintText: '제품명이나 브랜드를 검색해 보세요',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: _query.isEmpty
            ? null
            : IconButton(
                tooltip: '지우기',
                icon: const Icon(Icons.close),
                onPressed: () {
                  _searchController.clear();
                  setState(() => _query = '');
                },
              ),
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(vertical: 14),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28),
          borderSide: const BorderSide(color: borderColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(28),
          borderSide: BorderSide(color: groupColor(_group), width: 1.5),
        ),
      ),
    );
  }

  void _scrollDeals(double delta) {
    if (!_dealsController.hasClients) return;
    final position = _dealsController.position;
    final target = (_dealsController.offset + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    unawaited(
      _dealsController.animateTo(
        target,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      ),
    );
  }

  Widget _buildSectionTitle(
    String title, {
    String? trailing,
    Widget? action,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 10),
      child: Row(
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
          const Spacer(),
          if (trailing != null)
            Text(
              trailing,
              style: const TextStyle(color: mutedTextColor, fontSize: 12),
            ),
          if (action != null) action,
        ],
      ),
    );
  }

  Widget _buildCategoryTile(CatalogCategory category) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _openCategory(category),
        child: Ink(
          padding: const EdgeInsets.all(8),
          decoration: cardDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  height: 84,
                  width: double.infinity,
                  child: ProductArt(
                    kind: artKindFor(category.name, category.group),
                    tint: artTintFor(category.name, category.group),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  category.name,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  '제품 ${category.products.length}개',
                  style: const TextStyle(color: mutedTextColor, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDealCard(({CatalogProduct product, CatalogCategory category}) deal) {
    final product = deal.product;
    final offer = discountOffer(product)!;
    final percent = discountPercent(offer);
    return SizedBox(
      width: 150,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _openItem(product, deal.category),
          child: Ink(
            padding: const EdgeInsets.all(8),
            decoration: cardDecoration(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CatalogPhoto(
                  product: product,
                  group: deal.category.group,
                  categoryName: deal.category.name,
                ),
                const SizedBox(height: 6),
                Text(
                  product.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, height: 1.2),
                ),
                const Spacer(),
                Row(
                  children: [
                    Text(
                      '$percent%',
                      style: const TextStyle(
                        color: redColor,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        formatWon(offer.price),
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                SiteBadge(site: offer.site, compact: true),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSearchResult(
    ({CatalogProduct product, CatalogCategory category}) hit,
  ) {
    final product = hit.product;
    final lowest = product.lowestOffer;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _openItem(product, hit.category),
          child: Ink(
            padding: const EdgeInsets.all(10),
            decoration: cardDecoration(),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 64,
                    height: 64,
                    child: ProductThumb(product: product, category: hit.category),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${hit.category.name} · ${product.brand}',
                        style: const TextStyle(
                          color: mutedTextColor,
                          fontSize: 12,
                        ),
                      ),
                      Text(
                        product.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Text(
                            formatWon(lowest.price),
                            style: const TextStyle(
                              color: redColor,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(width: 6),
                          for (final offer in product.offers)
                            Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: SiteBadge(site: offer.site, compact: true),
                            ),
                        ],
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

  List<Widget> _buildBrowse() {
    final categories = [
      for (final category in catalogCategories)
        if (category.group == _group) category,
    ];
    final deals = dealsOf(_group);
    return [
      _buildSectionTitle('$_group 카테고리'),
      GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 200,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          mainAxisExtent: 152,
        ),
        itemCount: categories.length,
        itemBuilder: (context, index) => _buildCategoryTile(categories[index]),
      ),
      if (deals.isNotEmpty) ...[
        _buildSectionTitle(
          '지금 할인 중',
          trailing: '$priceCheckedDate 기준',
          action: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                key: const Key('dealsPrev'),
                visualDensity: VisualDensity.compact,
                tooltip: '이전',
                icon: const Icon(Icons.chevron_left),
                onPressed: () => _scrollDeals(-320),
              ),
              IconButton(
                key: const Key('dealsNext'),
                visualDensity: VisualDensity.compact,
                tooltip: '다음',
                icon: const Icon(Icons.chevron_right),
                onPressed: () => _scrollDeals(320),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 250,
          child: ListView.separated(
            controller: _dealsController,
            scrollDirection: Axis.horizontal,
            itemCount: deals.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (context, index) => _buildDealCard(deals[index]),
          ),
        ),
      ],
    ];
  }

  List<Widget> _buildSearchResults() {
    final hits = searchCatalog(_query);
    if (hits.isEmpty) {
      return [
        const Padding(
          padding: EdgeInsets.only(top: 40),
          child: Center(
            child: Text(
              '검색 결과가 없어요',
              style: TextStyle(color: mutedTextColor),
            ),
          ),
        ),
      ];
    }
    return [
      _buildSectionTitle('검색 결과', trailing: '${hits.length}개'),
      for (final hit in hits) _buildSearchResult(hit),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.grid_view_rounded),
            SizedBox(width: 8),
            Text('CareLens'),
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildBanner(),
          const SizedBox(height: 14),
          _buildSearchField(),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              segments: [
                for (final group in catalogGroups)
                  ButtonSegment<String>(value: group, label: Text(group)),
              ],
              selected: {_group},
              onSelectionChanged: (selected) =>
                  setState(() => _group = selected.first),
            ),
          ),
          ..._query.isEmpty ? _buildBrowse() : _buildSearchResults(),
        ],
      ),
    );
  }
}

/// Offer with the biggest discount for [product], or null without a discount.
ShopOffer? discountOffer(CatalogProduct product) {
  ShopOffer? best;
  for (final offer in product.offers) {
    if (offer.originalPrice == null) continue;
    if (best == null || discountPercent(offer) > discountPercent(best)) {
      best = offer;
    }
  }
  return best;
}

/// Discount of [offer] in percent (0 when it has no original price).
int discountPercent(ShopOffer offer) {
  final original = offer.originalPrice;
  if (original == null || original <= 0) return 0;
  return ((original - offer.price) * 100 / original).round();
}

/// Discounted products of one group, biggest discount first.
List<({CatalogProduct product, CatalogCategory category})> dealsOf(
  String group, {
  int limit = 8,
}) {
  final deals = <({CatalogProduct product, CatalogCategory category})>[
    for (final category in catalogCategories)
      if (category.group == group)
        for (final product in category.products)
          if (discountOffer(product) != null)
            (product: product, category: category),
  ];
  deals.sort(
    (a, b) => discountPercent(discountOffer(b.product)!)
        .compareTo(discountPercent(discountOffer(a.product)!)),
  );
  return deals.take(limit).toList();
}

/// Catalog products whose name or brand contains [query].
List<({CatalogProduct product, CatalogCategory category})> searchCatalog(
  String query,
) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return const [];
  return [
    for (final category in catalogCategories)
      for (final product in category.products)
        if (product.displayName.toLowerCase().contains(needle) ||
            product.brand.toLowerCase().contains(needle) ||
            category.name.toLowerCase().contains(needle))
          (product: product, category: category),
  ];
}

const Map<String, Color> siteColors = {
  '올리브영': Color(0xFF7FB800),
  '쿠팡': Color(0xFFE5342B),
  '아이허브': Color(0xFF4C8B2B),
};

const Map<String, String> siteShortNames = {
  '올리브영': '올영',
  '쿠팡': '쿠팡',
  '아이허브': 'iHerb',
};

/// Small colored badge that stands in for a shopping site's logo.
class SiteBadge extends StatelessWidget {
  const SiteBadge({super.key, required this.site, this.compact = false});

  final String site;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 8,
        vertical: compact ? 2 : 4,
      ),
      decoration: BoxDecoration(
        color: siteColors[site] ?? mutedTextColor,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        siteShortNames[site] ?? site,
        style: TextStyle(
          color: Colors.white,
          fontSize: compact ? 11 : 12,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

/// What kind of container is drawn for a category.
enum ArtKind {
  pillBottle,
  capsules,
  softgel,
  sachet,
  tonerBottle,
  dropper,
  jar,
  tube,
  pump,
  lip,
}

const Map<String, ArtKind> categoryArt = {
  '오메가3': ArtKind.softgel,
  '마그네슘': ArtKind.pillBottle,
  '유산균': ArtKind.capsules,
  '비타민D': ArtKind.softgel,
  '멀티비타민': ArtKind.pillBottle,
  '비타민 C': ArtKind.capsules,
  '루테인': ArtKind.softgel,
  '콜라겐': ArtKind.sachet,
  '밀크씨슬': ArtKind.pillBottle,
  '칼슘': ArtKind.capsules,
  '토너': ArtKind.tonerBottle,
  '에센스': ArtKind.dropper,
  '크림': ArtKind.jar,
  '선크림': ArtKind.tube,
  '클렌징': ArtKind.pump,
  '마스크팩': ArtKind.sachet,
  '앰플': ArtKind.dropper,
  '립케어': ArtKind.lip,
  '바디로션': ArtKind.pump,
  '비타민B': ArtKind.pillBottle,
  '홍삼': ArtKind.sachet,
  '코엔자임Q10': ArtKind.softgel,
  '글루코사민': ArtKind.capsules,
  '아이크림': ArtKind.jar,
  '쿠션': ArtKind.jar,
  '샴푸': ArtKind.pump,
  '헤어에센스': ArtKind.dropper,
  '틴트': ArtKind.lip,
  '미스트': ArtKind.tonerBottle,
};

const List<Color> supplementTints = [
  Color(0xFF0F766E),
  Color(0xFFE0A030),
  Color(0xFF3B7DD8),
  Color(0xFF4CA06A),
  Color(0xFF8E63CE),
];

const List<Color> cosmeticTints = [
  Color(0xFFE5708A),
  Color(0xFFEE9A6E),
  Color(0xFFA98FD8),
  Color(0xFF5FAFD6),
  Color(0xFF6FC4A0),
];

/// Accent color of a group (영양제 / 화장품).
Color groupColor(String group) =>
    group == '화장품' ? const Color(0xFFD9627A) : tealColor;

ArtKind artKindFor(String? category, String group) =>
    categoryArt[category] ??
    (group == '화장품' ? ArtKind.jar : ArtKind.pillBottle);

Color artTintFor(String seedText, String group) {
  final seed = seedText.codeUnits.fold<int>(0, (sum, unit) => sum + unit);
  final tints = group == '화장품' ? cosmeticTints : supplementTints;
  return tints[seed % tints.length];
}

/// A drawn picture of a supplement bottle, capsule, cosmetic bottle and so on.
class ProductArt extends StatelessWidget {
  const ProductArt({super.key, required this.kind, required this.tint});

  final ArtKind kind;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.lerp(tint, Colors.white, 0.9)!,
            Color.lerp(tint, Colors.white, 0.72)!,
          ],
        ),
      ),
      child: CustomPaint(
        painter: _ArtPainter(kind, tint),
        size: Size.infinite,
      ),
    );
  }
}

class _ArtPainter extends CustomPainter {
  _ArtPainter(this.kind, this.tint);

  final ArtKind kind;
  final Color tint;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final dark = Color.lerp(tint, Colors.black, 0.28)!;
    final light = Color.lerp(tint, Colors.white, 0.55)!;
    Paint fill(Color color) => Paint()..color = color;
    double x(double v) => v * w;
    double y(double v) => v * h;
    RRect box(double l, double t, double r, double b, [double radius = 0.03]) =>
        RRect.fromLTRBR(x(l), y(t), x(r), y(b), Radius.circular(radius * w));

    canvas.drawOval(
      Rect.fromLTRB(x(0.22), y(0.83), x(0.78), y(0.93)),
      fill(Colors.black12),
    );

    switch (kind) {
      case ArtKind.pillBottle:
        canvas.drawRRect(box(0.3, 0.3, 0.7, 0.86, 0.06), fill(tint));
        canvas.drawRRect(box(0.33, 0.15, 0.67, 0.31), fill(dark));
        canvas.drawRRect(box(0.3, 0.5, 0.7, 0.72, 0), fill(Colors.white));
        canvas.drawRRect(box(0.36, 0.57, 0.64, 0.61, 0.01), fill(tint));
        canvas.drawRRect(box(0.36, 0.64, 0.56, 0.67, 0.01), fill(light));
        canvas.drawRRect(box(0.34, 0.34, 0.38, 0.8, 0.02), fill(light));
      case ArtKind.capsules:
        canvas.save();
        canvas.translate(x(0.5), y(0.46));
        canvas.rotate(-0.6);
        canvas.drawRRect(
          RRect.fromLTRBR(-0.3 * w, -0.1 * w, 0, 0.1 * w, Radius.circular(0.1 * w)),
          fill(tint),
        );
        canvas.drawRRect(
          RRect.fromLTRBR(0, -0.1 * w, 0.3 * w, 0.1 * w, Radius.circular(0.1 * w)),
          fill(Colors.white),
        );
        canvas.restore();
        canvas.drawCircle(Offset(x(0.3), y(0.76)), x(0.09), fill(light));
        canvas.drawCircle(Offset(x(0.72), y(0.74)), x(0.08), fill(dark));
        canvas.drawCircle(Offset(x(0.3), y(0.76)), x(0.03), fill(Colors.white));
      case ArtKind.softgel:
        void gel(double cx, double cy, double angle, Color color) {
          canvas.save();
          canvas.translate(x(cx), y(cy));
          canvas.rotate(angle);
          canvas.drawOval(
            Rect.fromCenter(center: Offset.zero, width: 0.34 * w, height: 0.2 * w),
            fill(color),
          );
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(-0.06 * w, -0.04 * w),
              width: 0.12 * w,
              height: 0.05 * w,
            ),
            fill(Colors.white54),
          );
          canvas.restore();
        }
        gel(0.4, 0.62, -0.4, tint);
        gel(0.62, 0.42, 0.5, light);
        gel(0.66, 0.7, 0.1, dark);
      case ArtKind.sachet:
        canvas.drawRRect(box(0.28, 0.16, 0.72, 0.84, 0.03), fill(tint));
        canvas.drawRRect(box(0.28, 0.16, 0.72, 0.23, 0.01), fill(dark));
        canvas.drawRRect(box(0.28, 0.77, 0.72, 0.84, 0.01), fill(dark));
        canvas.drawCircle(Offset(x(0.5), y(0.5)), x(0.12), fill(Colors.white));
        canvas.drawCircle(Offset(x(0.5), y(0.5)), x(0.05), fill(light));
      case ArtKind.tonerBottle:
        canvas.drawRRect(box(0.42, 0.2, 0.58, 0.36, 0.01), fill(dark));
        canvas.drawRRect(box(0.38, 0.1, 0.62, 0.22), fill(dark));
        canvas.drawRRect(box(0.3, 0.34, 0.7, 0.86, 0.08), fill(light));
        canvas.drawRRect(box(0.3, 0.52, 0.7, 0.86, 0.08), fill(tint));
        canvas.drawRRect(box(0.34, 0.6, 0.66, 0.76, 0.01), fill(Colors.white));
        canvas.drawRRect(box(0.38, 0.66, 0.62, 0.7, 0.01), fill(tint));
      case ArtKind.dropper:
        canvas.drawRRect(box(0.44, 0.1, 0.56, 0.34, 0.06), fill(dark));
        canvas.drawRRect(box(0.38, 0.32, 0.62, 0.43, 0.02), fill(dark));
        canvas.drawRRect(box(0.32, 0.42, 0.68, 0.86, 0.08), fill(tint));
        canvas.drawRRect(box(0.36, 0.56, 0.64, 0.74, 0.01), fill(Colors.white));
        canvas.drawRRect(box(0.4, 0.62, 0.6, 0.66, 0.01), fill(tint));
        canvas.drawRRect(box(0.35, 0.46, 0.39, 0.82, 0.02), fill(light));
      case ArtKind.jar:
        canvas.drawRRect(box(0.2, 0.38, 0.8, 0.54, 0.05), fill(dark));
        canvas.drawRRect(box(0.22, 0.52, 0.78, 0.86, 0.08), fill(light));
        canvas.drawRRect(box(0.3, 0.6, 0.7, 0.76, 0.01), fill(Colors.white));
        canvas.drawRRect(box(0.36, 0.66, 0.64, 0.7, 0.01), fill(tint));
        canvas.drawRRect(box(0.24, 0.42, 0.3, 0.5, 0.01), fill(light));
      case ArtKind.tube:
        canvas.drawRRect(box(0.34, 0.08, 0.66, 0.2, 0.01), fill(dark));
        canvas.drawRRect(box(0.34, 0.16, 0.66, 0.76, 0.04), fill(tint));
        canvas.drawRRect(box(0.38, 0.74, 0.62, 0.88, 0.03), fill(dark));
        canvas.drawCircle(Offset(x(0.5), y(0.44)), x(0.09), fill(Colors.white));
        canvas.drawCircle(Offset(x(0.5), y(0.44)), x(0.04), fill(light));
        canvas.drawRRect(box(0.37, 0.22, 0.4, 0.68, 0.02), fill(light));
      case ArtKind.pump:
        canvas.drawRRect(box(0.4, 0.1, 0.68, 0.2, 0.03), fill(dark));
        canvas.drawRRect(box(0.47, 0.18, 0.53, 0.36, 0.01), fill(dark));
        canvas.drawRRect(box(0.4, 0.34, 0.6, 0.44, 0.02), fill(dark));
        canvas.drawRRect(box(0.3, 0.42, 0.7, 0.86, 0.07), fill(tint));
        canvas.drawRRect(box(0.34, 0.54, 0.66, 0.74, 0.01), fill(Colors.white));
        canvas.drawRRect(box(0.4, 0.62, 0.6, 0.66, 0.01), fill(tint));
        canvas.drawRRect(box(0.33, 0.46, 0.37, 0.82, 0.02), fill(light));
      case ArtKind.lip:
        final stick = Path()
          ..moveTo(x(0.4), y(0.48))
          ..lineTo(x(0.4), y(0.3))
          ..lineTo(x(0.6), y(0.2))
          ..lineTo(x(0.6), y(0.48))
          ..close();
        canvas.drawPath(stick, fill(tint));
        canvas.drawRRect(box(0.37, 0.46, 0.63, 0.86, 0.04), fill(dark));
        canvas.drawRRect(box(0.37, 0.46, 0.63, 0.54, 0.01), fill(light));
        canvas.drawRRect(box(0.41, 0.6, 0.45, 0.82, 0.02), fill(Colors.white24));
    }
  }

  @override
  bool shouldRepaint(covariant _ArtPainter oldDelegate) =>
      oldDelegate.kind != kind || oldDelegate.tint != tint;
}

/// Square product photo, or a drawn placeholder when there is no photo.
class CatalogPhoto extends StatelessWidget {
  const CatalogPhoto({
    super.key,
    required this.product,
    required this.group,
    this.categoryName,
  });

  final CatalogProduct product;
  final String group;
  final String? categoryName;

  Widget _buildPlaceholder() {
    return ProductArt(
      kind: artKindFor(categoryName, group),
      tint: artTintFor(product.name, group),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: _buildImage(product, _buildPlaceholder),
      ),
    );
  }
}

/// The product photo (network address or `assets/products/<id>.jpg`), or
/// the drawn picture from [placeholder] when there is none.
Widget _buildImage(CatalogProduct product, Widget Function() placeholder) {
  final url = product.imageUrl;
  if (url != null) {
    return Image.network(
      url,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => placeholder(),
    );
  }
  final id = product.id;
  if (id != null) {
    return Image.asset(
      'assets/products/$id.jpg',
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => placeholder(),
    );
  }
  return placeholder();
}

/// Small product picture for lists: photo when present, else the drawing.
class ProductThumb extends StatelessWidget {
  const ProductThumb({super.key, required this.product, required this.category});

  final CatalogProduct product;
  final CatalogCategory category;

  @override
  Widget build(BuildContext context) {
    return _buildImage(
      product,
      () => ProductArt(
        kind: artKindFor(category.name, category.group),
        tint: artTintFor(product.name, category.group),
      ),
    );
  }
}

/// Grid card with photo, brand, name, price and the sites that sell it.
class CatalogProductCard extends StatelessWidget {
  const CatalogProductCard({
    super.key,
    required this.product,
    required this.group,
    required this.onTap,
    this.categoryName,
  });

  final CatalogProduct product;
  final String group;
  final String? categoryName;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final lowest = product.lowestOffer;
    final originalPrice = lowest.originalPrice;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Ink(
          padding: const EdgeInsets.all(10),
          decoration: cardDecoration(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CatalogPhoto(
                product: product,
                group: group,
                categoryName: categoryName,
              ),
              const SizedBox(height: 8),
              Text(
                product.brand,
                style: const TextStyle(
                  color: mutedTextColor,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                product.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, height: 1.2),
              ),
              const SizedBox(height: 6),
              if (originalPrice != null)
                Text(
                  formatWon(originalPrice),
                  style: const TextStyle(
                    color: mutedTextColor,
                    fontSize: 12,
                    decoration: TextDecoration.lineThrough,
                  ),
                ),
              Text(
                product.offers.length > 1
                    ? '${product.offers.length}개 쇼핑몰 비교'
                    : '${lowest.site}에서 판매',
                style: const TextStyle(color: mutedTextColor, fontSize: 11),
              ),
              Row(
                children: [
                  if (originalPrice != null) ...[
                    Text(
                      '${discountPercent(lowest)}%',
                      style: const TextStyle(
                        color: redColor,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  Expanded(
                    child: Text(
                      formatWon(lowest.price),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final offer in product.offers)
                    SiteBadge(site: offer.site, compact: true),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class PriceChart extends StatelessWidget {
  const PriceChart({super.key, required this.series, this.height = 160});

  final Map<String, List<int>> series;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(painter: _PriceChartPainter(series)),
    );
  }
}

class _PriceChartPainter extends CustomPainter {
  _PriceChartPainter(this.series);

  final Map<String, List<int>> series;

  @override
  void paint(Canvas canvas, Size size) {
    final values = [for (final line in series.values) ...line];
    if (values.isEmpty) return;
    var minValue = values.reduce(math.min);
    var maxValue = values.reduce(math.max);
    if (minValue == maxValue) {
      minValue -= 1;
      maxValue += 1;
    }
    final padding = (maxValue - minValue) * 0.15;
    final low = minValue - padding;
    final high = maxValue + padding;
    const margin = 8.0;
    final width = size.width - margin * 2;
    final height = size.height - margin * 2;

    final gridPaint = Paint()
      ..color = borderColor
      ..strokeWidth = 1;
    for (var i = 0; i < 4; i++) {
      final y = margin + height * i / 3;
      canvas.drawLine(
        Offset(margin, y),
        Offset(size.width - margin, y),
        gridPaint,
      );
    }

    for (final entry in series.entries) {
      final color = siteColors[entry.key] ?? mutedTextColor;
      final linePaint = Paint()
        ..color = color
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round;
      final points = entry.value;
      final path = Path();
      Offset? last;
      for (var i = 0; i < points.length; i++) {
        final x = margin + (points.length == 1 ? width / 2 : width * i / (points.length - 1));
        final y = margin + height * (1 - (points[i] - low) / (high - low));
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
        last = Offset(x, y);
      }
      canvas.drawPath(path, linePaint);
      if (last != null) {
        canvas.drawCircle(last, 4, Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PriceChartPainter oldDelegate) =>
      oldDelegate.series != series;
}

/// Shows the example products of one [CatalogCategory] as photo cards.
class CategoryPage extends StatelessWidget {
  const CategoryPage({super.key, required this.category, this.urlLauncher});

  final CatalogCategory category;
  final UrlLauncher? urlLauncher;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(category.name),
      ),
      body: GridView.builder(
        padding: const EdgeInsets.all(16),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 200,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          mainAxisExtent: 340,
        ),
        itemCount: category.products.length,
        itemBuilder: (context, index) {
          final product = category.products[index];
          return CatalogProductCard(
            product: product,
            group: category.group,
            categoryName: category.name,
            onTap: () {
              unawaited(RecentViewed.add(category, product));
              Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => CatalogItemPage(
                  product: product,
                  category: category,
                  urlLauncher: urlLauncher,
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

/// Shows one example product, its price on each site and search buttons.
class CatalogItemPage extends StatelessWidget {
  const CatalogItemPage({
    super.key,
    required this.product,
    required this.category,
    this.urlLauncher,
  });

  final CatalogProduct product;
  final CatalogCategory category;
  final UrlLauncher? urlLauncher;

  Future<void> _openOffer(BuildContext context, ShopOffer offer) async {
    final messenger = ScaffoldMessenger.of(context);
    final direct = offer.url == null ? null : Uri.tryParse(offer.url!);
    final site = shopSearchSites.firstWhere((s) => s.label == offer.site);
    final uri = direct ?? site.build(product.displayName);
    final launcher = urlLauncher ?? _defaultLaunchUrl;
    var launched = false;
    try {
      launched = await launcher(uri);
    } catch (_) {
      launched = false;
    }
    if (!launched) {
      messenger.showSnackBar(
        SnackBar(content: Text('${offer.site} 페이지를 열 수 없습니다')),
      );
    }
  }

  Widget _buildOfferRow(BuildContext context, ShopOffer offer, bool isLowest) {
    return InkWell(
      key: Key('offer_${offer.site}'),
      borderRadius: BorderRadius.circular(16),
      onTap: () => unawaited(_openOffer(context, offer)),
      child: Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: cardDecoration(
        border: isLowest ? greenColor : borderColor,
        width: isLowest ? 2 : 1,
      ),
      child: Row(
        children: [
          SiteBadge(site: offer.site),
          const SizedBox(width: 10),
          Expanded(
            child: Row(
              children: [
                Text(
                  formatWon(offer.price),
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (offer.originalPrice != null) ...[
                  const SizedBox(width: 6),
                  Text(
                    formatWon(offer.originalPrice!),
                    style: const TextStyle(
                      color: mutedTextColor,
                      fontSize: 12,
                      decoration: TextDecoration.lineThrough,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (isLowest)
            const Text(
              '최저',
              style: TextStyle(
                color: greenColor,
                fontSize: 13,
                fontWeight: FontWeight.bold,
              ),
            ),
          const SizedBox(width: 8),
          const Icon(Icons.open_in_new, size: 18, color: mutedTextColor),
        ],
      ),
    ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lowest = product.lowestOffer;
    final sorted = [...product.offers]
      ..sort((a, b) => a.price.compareTo(b.price));
    return Scaffold(
      appBar: AppBar(
        title: Text(category.name),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 240),
              child: CatalogPhoto(
                product: product,
                group: category.group,
                categoryName: category.name,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            product.brand,
            style: const TextStyle(
              color: mutedTextColor,
              fontSize: 13,
              fontWeight: FontWeight.bold,
            ),
          ),
          Text(
            product.name,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: cardDecoration(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '최저가',
                  style: TextStyle(color: mutedTextColor, fontSize: 12),
                ),
                const SizedBox(height: 2),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      formatWon(lowest.price),
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(width: 8),
                    SiteBadge(site: lowest.site, compact: true),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    key: Key('direct_${lowest.site}'),
                    onPressed: () => unawaited(_openOffer(context, lowest)),
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: Text('${lowest.site}에서 최저가로 보기'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            '쇼핑몰별 가격 (${sorted.length}곳)',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 2),
          const Text(
            '낮은 가격 순이에요. 누르면 해당 상품 페이지로 이동해요',
            style: TextStyle(color: mutedTextColor, fontSize: 12),
          ),
          const SizedBox(height: 8),
          for (final offer in sorted)
            _buildOfferRow(context, offer, identical(offer, lowest)),
          if (sorted.length == 1)
            const Text(
              '지금은 확인된 판매처가 1곳이에요. 다른 몰에서도 팔면 가격이 함께 비교돼요',
              style: TextStyle(color: mutedTextColor, fontSize: 12),
            ),
          const SizedBox(height: 12),
          ShopSearchCard(query: product.displayName, urlLauncher: urlLauncher),
          const Text(
            '$priceCheckedDate에 쇼핑몰 페이지에서 확인한 가격이에요. 가격과 기획 구성은 수시로 바뀌니 구매 전에 한 번 더 확인하고, 산 뒤에는 내 프로필에서 기록하세요',
            style: TextStyle(color: mutedTextColor, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

class CareLensApp extends StatelessWidget {
  const CareLensApp({super.key, this.urlLauncher});

  final UrlLauncher? urlLauncher;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CareLens',
      debugShowCheckedModeBanner: false,
      scrollBehavior: const DragScrollBehavior(),
      theme: ThemeData(
        brightness: Brightness.light,
        colorScheme: ColorScheme.fromSeed(
          seedColor: tealColor,
          brightness: Brightness.light,
        ).copyWith(
          primary: tealColor,
          onPrimary: Colors.white,
          surface: Colors.white,
          onSurface: inkColor,
        ),
        scaffoldBackgroundColor: backgroundColor,
        appBarTheme: const AppBarTheme(
          backgroundColor: backgroundColor,
          foregroundColor: inkColor,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          titleTextStyle: TextStyle(
            color: inkColor,
            fontSize: 19,
            fontWeight: FontWeight.w800,
          ),
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          indicatorColor: tealColor.withAlpha(36),
        ),
        segmentedButtonTheme: SegmentedButtonThemeData(
          style: ButtonStyle(
            backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected)
                  ? tealColor
                  : Colors.white,
            ),
            foregroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.selected)
                  ? Colors.white
                  : mutedTextColor,
            ),
            side: const WidgetStatePropertyAll(BorderSide(color: borderColor)),
          ),
        ),
        useMaterial3: true,
      ),
      builder: (context, child) => PhoneFrame(child: child ?? const SizedBox()),
      home: HomeShell(urlLauncher: urlLauncher),
    );
  }
}

/// Lets a mouse or trackpad drag lists sideways like a finger does.
class DragScrollBehavior extends MaterialScrollBehavior {
  const DragScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.stylus,
    PointerDeviceKind.trackpad,
  };
}

/// Shows the app at phone width in the middle of a wide window.
///
/// On a narrow window (a real phone) the app fills the screen as usual.
class PhoneFrame extends StatelessWidget {
  const PhoneFrame({super.key, required this.child});

  static const double phoneWidth = 420;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    if (width <= phoneWidth + 40) return child;
    return ColoredBox(
      color: const Color(0xFFE6EAEE),
      child: Center(
        child: Container(
          width: phoneWidth,
          margin: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: const Color(0xFF222B33), width: 6),
          ),
          clipBehavior: Clip.antiAlias,
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            removeBottom: true,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Shows a product photo, or its first letter when there is no usable photo.
class ProductImage extends StatelessWidget {
  const ProductImage({super.key, required this.product, this.size = 44});

  final Product product;
  final double size;

  Widget _buildFallback() {
    final group = product.category == '화장품' ? '화장품' : '영양제';
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: size,
        height: size,
        child: ProductArt(
          kind: artKindFor(product.name, group),
          tint: artTintFor(product.name, group),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final url = product.imageUrl;
    if (url == null) return _buildFallback();
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _buildFallback(),
      ),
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
        : const Color(0xFFFDE8E5);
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

  Future<void> _deleteProduct(Product product) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('제품 삭제'),
        content: Text('${product.name}과(와) 가격 기록을 삭제할까요?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('취소'),
          ),
          FilledButton(
            key: const Key('confirmDeleteButton'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('삭제'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (confirmed != true) return;
    setState(() {
      _hasMutatedBeforeLoad = true;
      _products.remove(product);
    });
    await _storage.save(_products);
    if (!mounted) return;
  }

  Widget _buildCard(Product product) {
    final lowest = product.lowest;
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
                ProductImage(product: product),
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
                IconButton(
                  key: Key('delete_${product.name}'),
                  tooltip: '삭제',
                  icon: const Icon(Icons.delete_outline, color: mutedTextColor),
                  onPressed: () => unawaited(_deleteProduct(product)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _recordPurchase(
    ({CatalogProduct product, CatalogCategory category}) item,
  ) async {
    final record = await Navigator.of(context).push<PriceRecord>(
      MaterialPageRoute<PriceRecord>(
        builder: (_) => PurchaseRecordPage(
          product: item.product,
          category: item.category,
          urlLauncher: widget.urlLauncher,
        ),
      ),
    );
    if (!mounted || record == null) return;
    final name = item.product.displayName;
    Product? mine;
    for (final product in _products) {
      if (product.name == name) mine = product;
    }
    setState(() {
      _hasMutatedBeforeLoad = true;
      if (mine == null) {
        _products.add(
          Product(
            name: name,
            category: item.category.group,
            records: [record],
          ),
        );
      } else {
        mine.records.add(record);
      }
    });
    await _storage.save(_products);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$name 구매 가격을 기록했어요')),
    );
  }

  Widget _buildRecentTile(
    ({CatalogProduct product, CatalogCategory category}) item,
  ) {
    final product = item.product;
    return SizedBox(
      width: 230,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: Key('recent_${product.name}'),
          borderRadius: BorderRadius.circular(16),
          onTap: () => unawaited(_recordPurchase(item)),
          child: Ink(
            padding: const EdgeInsets.all(10),
            decoration: cardDecoration(),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 64,
                    height: 64,
                    child: ProductThumb(product: product, category: item.category),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        product.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, height: 1.2),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        '구매 가격 기록',
                        style: TextStyle(
                          color: tealColor,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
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

  Widget _buildRecent() {
    return ValueListenableBuilder<List<String>>(
      valueListenable: RecentViewed.keys,
      builder: (context, keys, _) {
        final items = [
          for (final key in keys)
            if (RecentViewed.find(key) case final found?) found,
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Text(
                  '최근 본 제품',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
                Spacer(),
                Text(
                  '눌러서 구매 가격 기록',
                  style: TextStyle(color: mutedTextColor, fontSize: 12),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (items.isEmpty)
              const Text(
                '홈에서 제품을 둘러보면 여기에 자동으로 쌓여요',
                style: TextStyle(color: mutedTextColor, fontSize: 13),
              )
            else
              SizedBox(
                height: 88,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, index) => _buildRecentTile(items[index]),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildSummary() {
    final recordCount = _products.fold<int>(
      0,
      (sum, product) => sum + product.records.length,
    );
    Widget stat(String label, String value) => Expanded(
          child: Column(
            children: [
              Text(
                value,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ],
          ),
        );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [tealColor, Color(0xFF3FA79B)],
        ),
      ),
      child: Row(
        children: [
          stat('내 제품', '${_products.length}'),
          Container(width: 1, height: 36, color: Colors.white30),
          stat('가격 기록', '$recordCount'),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.person_outline),
            SizedBox(width: 8),
            Text('내 프로필'),
          ],
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Expanded(
              child: ListView(
                children: [
                  _buildSummary(),
                  const SizedBox(height: 16),
                  _buildRecent(),
                  const SizedBox(height: 16),
                  if (_products.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 32),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.inventory_2_outlined,
                              size: 48,
                              color: mutedTextColor,
                            ),
                            SizedBox(height: 8),
                            Text('제품을 추가해 주세요'),
                          ],
                        ),
                      ),
                    )
                  else
                    for (final product in _products) _buildCard(product),
                ],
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
  final TextEditingController _priceController = TextEditingController();
  String? _error;
  ({CatalogProduct product, CatalogCategory category})? _selected;
  String? _site;

  @override
  void dispose() {
    _nameController.dispose();
    _priceController.dispose();
    super.dispose();
  }

  void _onNameChanged(String _) {
    setState(() {
      final selected = _selected;
      if (selected != null &&
          _nameController.text.trim() != selected.product.displayName) {
        _selected = null;
        _site = null;
      }
      _error = null;
    });
  }

  void _select(({CatalogProduct product, CatalogCategory category}) hit) {
    final offer = hit.product.lowestOffer;
    setState(() {
      _selected = hit;
      _site = offer.site;
      _nameController.text = hit.product.displayName;
      _priceController.text = offer.price.toString();
      _error = null;
    });
  }

  void _selectSite(String site) {
    final selected = _selected;
    if (selected == null) return;
    final offer = selected.product.offers.firstWhere((o) => o.site == site);
    setState(() {
      _site = site;
      _priceController.text = offer.price.toString();
    });
  }

  void _save() {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '제품 이름을 입력해 주세요');
      return;
    }
    final selected = _selected;
    if (selected == null) {
      // A typed name that matches a registered product takes its category;
      // only a name nobody has registered needs the category chosen by hand.
      final hits = searchCatalog(name);
      final category = hits.isEmpty ? guessGroup(name) : hits.first.category.group;
      Navigator.of(context).pop(Product(name: name, category: category));
      return;
    }
    final price = int.tryParse(
      _priceController.text.replaceAll(',', '').replaceAll('원', '').trim(),
    );
    if (price == null || price <= 0) {
      setState(() => _error = '0보다 큰 가격을 입력해 주세요');
      return;
    }
    Navigator.of(context).pop(
      Product(
        name: name,
        category: selected.category.group,
        records: [
          PriceRecord(shop: _site!, price: price, date: DateTime.now()),
        ],
      ),
    );
  }

  Widget _buildSuggestion(
    ({CatalogProduct product, CatalogCategory category}) hit,
  ) {
    final lowest = hit.product.lowestOffer;
    return InkWell(
      key: Key('suggest_${hit.product.name}'),
      borderRadius: BorderRadius.circular(12),
      onTap: () => _select(hit),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 44,
                height: 44,
                child: ProductThumb(product: hit.product, category: hit.category),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    hit.product.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                  Text(
                    '${hit.product.brand} · 최저 ${formatWon(lowest.price)}',
                    style: const TextStyle(
                      color: mutedTextColor,
                      fontSize: 11,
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

  Widget _buildSelected(({CatalogProduct product, CatalogCategory category}) hit) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          '어디서 샀나요?',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          children: [
            for (final offer in hit.product.offers)
              ChoiceChip(
                key: Key('addShop_${offer.site}'),
                label: Text('${offer.site} ${formatWon(offer.price)}'),
                selected: _site == offer.site,
                onSelected: (_) => _selectSite(offer.site),
              ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('addPriceField'),
          controller: _priceController,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: '구매한 가격',
            suffixText: '원',
            border: OutlineInputBorder(),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    final query = _nameController.text.trim();
    final suggestions = selected == null && query.isNotEmpty
        ? searchCatalog(query).take(5).toList()
        : const <({CatalogProduct product, CatalogCategory category})>[];
    return AlertDialog(
      title: const Text('제품 추가'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const Key('nameField'),
                controller: _nameController,
                onChanged: _onNameChanged,
                decoration: InputDecoration(
                  labelText: '제품 이름',
                  hintText: '예: 오메가3',
                  border: const OutlineInputBorder(),
                  errorText: _error,
                ),
              ),
              if (suggestions.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text(
                  '등록된 제품에서 골라 보세요',
                  style: TextStyle(color: mutedTextColor, fontSize: 12),
                ),
                for (final hit in suggestions) _buildSuggestion(hit),
              ],
              const SizedBox(height: 12),
              if (selected != null)
                _buildSelected(selected)
              else if (query.isNotEmpty && suggestions.isEmpty)
                const Text(
                  '등록된 제품이 없어요. 이름 그대로 추가할 수 있어요',
                  style: TextStyle(color: mutedTextColor, fontSize: 12),
                ),
            ],
          ),
        ),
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
      final sites = shopSearchSites.where((s) => s.label == record.shop);
      if (sites.isEmpty) {
        _showMessage('${record.shop}의 상품 주소가 없어요');
        return;
      }
      final launcher = widget.urlLauncher ?? _defaultLaunchUrl;
      var launched = false;
      try {
        launched = await launcher(sites.first.build(widget.product.name));
      } catch (_) {
        launched = false;
      }
      if (!mounted) return;
      if (!launched) _showMessage('${record.shop} 페이지를 열 수 없습니다');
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
                    child: Row(
                      children: [
                        ProductImage(product: product, size: 56),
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
                      ],
                    ),
                  ),
                  ShopSearchCard(
                    query: product.name,
                    urlLauncher: widget.urlLauncher,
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

/// Records the price the person paid for a product they looked at.
class PurchaseRecordPage extends StatefulWidget {
  const PurchaseRecordPage({
    super.key,
    required this.product,
    required this.category,
    this.urlLauncher,
  });

  final CatalogProduct product;
  final CatalogCategory category;
  final UrlLauncher? urlLauncher;

  @override
  State<PurchaseRecordPage> createState() => _PurchaseRecordPageState();
}

class _PurchaseRecordPageState extends State<PurchaseRecordPage> {
  late String _site = widget.product.lowestOffer.site;
  late final TextEditingController _priceController = TextEditingController(
    text: widget.product.lowestOffer.price.toString(),
  );
  String? _error;

  @override
  void dispose() {
    _priceController.dispose();
    super.dispose();
  }

  void _selectSite(String site) {
    final offer = widget.product.offers.firstWhere((o) => o.site == site);
    setState(() {
      _site = site;
      _priceController.text = offer.price.toString();
      _error = null;
    });
  }

  /// Opens the chosen site's page for this product.
  Future<void> _openSite() async {
    final messenger = ScaffoldMessenger.of(context);
    final offer = widget.product.offers.firstWhere((o) => o.site == _site);
    final direct = offer.url == null ? null : Uri.tryParse(offer.url!);
    final search = shopSearchSites.firstWhere((s) => s.label == _site);
    final launcher = widget.urlLauncher ?? _defaultLaunchUrl;
    var launched = false;
    try {
      launched = await launcher(direct ?? search.build(widget.product.displayName));
    } catch (_) {
      launched = false;
    }
    if (!launched) {
      messenger.showSnackBar(
        SnackBar(content: Text('$_site 페이지를 열 수 없습니다')),
      );
    }
  }

  void _save() {
    final price = int.tryParse(
      _priceController.text.replaceAll(',', '').replaceAll('원', '').trim(),
    );
    if (price == null || price <= 0) {
      setState(() => _error = '0보다 큰 가격을 입력해 주세요');
      return;
    }
    Navigator.of(context).pop(
      PriceRecord(shop: _site, price: price, date: DateTime.now()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final product = widget.product;
    return Scaffold(
      appBar: AppBar(title: const Text('구매 가격 기록')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: cardDecoration(),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 72,
                    height: 72,
                    child: ProductThumb(product: product, category: widget.category),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        product.brand,
                        style: const TextStyle(
                          color: mutedTextColor,
                          fontSize: 12,
                        ),
                      ),
                      Text(
                        product.name,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            '어디서 샀나요?',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final offer in product.offers)
                ChoiceChip(
                  key: Key('purchaseShop_${offer.site}'),
                  label: Text(offer.site),
                  selected: _site == offer.site,
                  onSelected: (_) => _selectSite(offer.site),
                ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const Key('purchaseOpenButton'),
              onPressed: () => unawaited(_openSite()),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: Text('$_site에서 제품 보러가기'),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            '구매한 가격',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('purchasePriceField'),
            controller: _priceController,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              suffixText: '원',
              filled: true,
              fillColor: cardColor,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: borderColor),
              ),
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            '확인된 가격을 채워 두었어요. 실제로 산 가격으로 고쳐 주세요.',
            style: TextStyle(color: mutedTextColor, fontSize: 12),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: redColor)),
          ],
          const SizedBox(height: 20),
          SizedBox(
            height: 52,
            child: FilledButton(
              key: const Key('purchaseSaveButton'),
              style: FilledButton.styleFrom(
                backgroundColor: tealColor,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: _save,
              child: const Text('이 가격으로 기록'),
            ),
          ),
        ],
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
                color: const Color(0xFFFDE8E5),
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
