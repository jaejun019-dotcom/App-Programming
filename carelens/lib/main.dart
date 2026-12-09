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

/// An example product sold on one or more shopping sites.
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

/// Example data only: brands and prices are made up for the demo.
const List<CatalogCategory> catalogCategories = [
  CatalogCategory(
    name: '오메가3',
    group: '영양제',
    products: [
      CatalogProduct(
        id: 'omega3_1',
        brand: '종근당건강',
        name: '프로메가 알티지 오메가3 듀얼 60정',
        real: true,
        offers: [ShopOffer('올리브영', 9000), ShopOffer('쿠팡', 9000), ShopOffer('아이허브', 9000)],
      ),
      CatalogProduct(
        id: 'omega3_2',
        brand: '고려은단',
        name: '퓨어 알티지 오메가3 60캡슐',
        real: true,
        offers: [ShopOffer('올리브영', 18000), ShopOffer('쿠팡', 18000), ShopOffer('아이허브', 18000)],
      ),
      CatalogProduct(
        id: 'omega3_3',
        brand: '뉴트리디데이',
        name: 'rTG 알티지 오메가3 골드 30캡슐',
        real: true,
        offers: [ShopOffer('올리브영', 12000), ShopOffer('쿠팡', 12000), ShopOffer('아이허브', 12000)],
      ),
      CatalogProduct(
        id: 'omega3_4',
        brand: '닥터린',
        name: '브이-알티지 오메가3 30캡슐',
        real: true,
        offers: [ShopOffer('올리브영', 13000), ShopOffer('쿠팡', 13000), ShopOffer('아이허브', 13000)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: 'rTG 오메가3 60캡슐',
        offers: [ShopOffer('올리브영', 25000), ShopOffer('쿠팡', 23800), ShopOffer('아이허브', 22500, originalPrice: 25000)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: 'EPA DHA 오메가3 1000mg 90캡슐',
        offers: [ShopOffer('쿠팡', 29200), ShopOffer('아이허브', 31500)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '식물성 알지오일 오메가3',
        offers: [ShopOffer('올리브영', 20700, originalPrice: 23000), ShopOffer('쿠팡', 22500)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '초임계 오메가3 120캡슐',
        offers: [ShopOffer('쿠팡', 35600)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '고함량 오메가3 180캡슐',
        offers: [ShopOffer('아이허브', 29100), ShopOffer('쿠팡', 27000, originalPrice: 30000)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '어린이 오메가3 츄어블',
        offers: [ShopOffer('올리브영', 18400), ShopOffer('아이허브', 21000)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '임산부 DHA 오메가3',
        offers: [ShopOffer('올리브영', 27500), ShopOffer('쿠팡', 26100), ShopOffer('아이허브', 24800, originalPrice: 27600)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '저온압착 오메가3 60캡슐',
        offers: [ShopOffer('쿠팡', 31500), ShopOffer('아이허브', 34000)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '오메가3 비타민D 듀얼',
        offers: [ShopOffer('올리브영', 23000, originalPrice: 25600), ShopOffer('쿠팡', 25000)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '프리미엄 오메가3 트리플',
        offers: [ShopOffer('아이허브', 36000)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '알래스카 오메가3 90캡슐',
        offers: [ShopOffer('올리브영', 24700, originalPrice: 28300), ShopOffer('아이허브', 24900, originalPrice: 27800)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '오메가3 비타민D 듀얼 60캡슐',
        offers: [ShopOffer('쿠팡', 20500, originalPrice: 23300)],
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
      CatalogProduct(
        id: 'mag_3',
        brand: '솔가',
        name: '마그네슘 시트레이트',
        real: true,
        offers: [ShopOffer('올리브영', 22000), ShopOffer('쿠팡', 22000), ShopOffer('아이허브', 22000)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '마그네슘 400mg 90정',
        offers: [ShopOffer('올리브영', 18000), ShopOffer('쿠팡', 17100), ShopOffer('아이허브', 16200, originalPrice: 18000)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '마그네슘 글리시네이트',
        offers: [ShopOffer('쿠팡', 21100), ShopOffer('아이허브', 22700)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '마그네슘 비타민B6',
        offers: [ShopOffer('올리브영', 14900, originalPrice: 16600), ShopOffer('쿠팡', 16200)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '수면 마그네슘 구미',
        offers: [ShopOffer('쿠팡', 25600)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '고함량 마그네슘 120정',
        offers: [ShopOffer('아이허브', 21000), ShopOffer('쿠팡', 19400, originalPrice: 21600)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '액상 마그네슘 스틱',
        offers: [ShopOffer('올리브영', 13200), ShopOffer('아이허브', 15100)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '마그네슘 칼슘 아연',
        offers: [ShopOffer('올리브영', 19800), ShopOffer('쿠팡', 18800), ShopOffer('아이허브', 17800, originalPrice: 19800)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '마그네슘 타우레이트',
        offers: [ShopOffer('쿠팡', 22700), ShopOffer('아이허브', 24400)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '저자극 마그네슘 60정',
        offers: [ShopOffer('올리브영', 16600, originalPrice: 18400), ShopOffer('쿠팡', 18000)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '마그네슘 비타민D 복합',
        offers: [ShopOffer('아이허브', 25900)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '마그네슘 글리시네이트 120정',
        offers: [ShopOffer('올리브영', 14700, originalPrice: 16300), ShopOffer('쿠팡', 13900, originalPrice: 15800), ShopOffer('아이허브', 15100)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '수면 케어 마그네슘 60정',
        offers: [ShopOffer('올리브영', 26300, originalPrice: 29200), ShopOffer('쿠팡', 22900), ShopOffer('아이허브', 25000, originalPrice: 27700)],
      ),
    ],
  ),
  CatalogCategory(
    name: '유산균',
    group: '영양제',
    products: [
      CatalogProduct(
        id: 'pro_1',
        brand: '종근당건강',
        name: '락토핏 골드 50포',
        real: true,
        offers: [ShopOffer('올리브영', 28000), ShopOffer('쿠팡', 28000), ShopOffer('아이허브', 28000)],
      ),
      CatalogProduct(
        id: 'pro_2',
        brand: '캘리포니아골드뉴트리션',
        name: '락토비프 30 프로바이오틱스 300억 60캡슐',
        real: true,
        offers: [ShopOffer('아이허브', 24807, originalPrice: 31803, url: 'https://kr.iherb.com/pr/california-gold-nutrition-lactobif-30-probiotics-30-billion-cfu-60-veggie-capsules/64009')],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '프로바이오틱스 30포',
        offers: [ShopOffer('올리브영', 28000), ShopOffer('쿠팡', 26600), ShopOffer('아이허브', 25200, originalPrice: 28000)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '생유산균 100억 60캡슐',
        offers: [ShopOffer('쿠팡', 32800), ShopOffer('아이허브', 35300)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '프리바이오틱스 유산균',
        offers: [ShopOffer('올리브영', 23200, originalPrice: 25800), ShopOffer('쿠팡', 25200)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '장 건강 유산균 90캡슐',
        offers: [ShopOffer('쿠팡', 39900)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '여성 질 유산균',
        offers: [ShopOffer('아이허브', 32600), ShopOffer('쿠팡', 30200, originalPrice: 33600)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '어린이 유산균 스틱',
        offers: [ShopOffer('올리브영', 20600), ShopOffer('아이허브', 23500)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '다이어트 유산균',
        offers: [ShopOffer('올리브영', 30800), ShopOffer('쿠팡', 29300), ShopOffer('아이허브', 27700, originalPrice: 30800)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '시너지 유산균 아연',
        offers: [ShopOffer('쿠팡', 35300), ShopOffer('아이허브', 38000)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '냉장 유산균 20포',
        offers: [ShopOffer('올리브영', 25800, originalPrice: 28700), ShopOffer('쿠팡', 28000)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '고함량 유산균 200억',
        offers: [ShopOffer('아이허브', 40300)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '장건강 프로바이오틱스 60캡슐',
        offers: [ShopOffer('쿠팡', 35800)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '락토바실러스 30포',
        offers: [ShopOffer('올리브영', 30000, originalPrice: 34000), ShopOffer('쿠팡', 27900), ShopOffer('아이허브', 28100)],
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
        brand: '캘리포니아골드뉴트리션',
        name: '비타민D3 5000IU',
        real: true,
        offers: [ShopOffer('올리브영', 15000), ShopOffer('쿠팡', 15000), ShopOffer('아이허브', 15000)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '비타민D 2000IU 90정',
        offers: [ShopOffer('올리브영', 15000), ShopOffer('쿠팡', 14200), ShopOffer('아이허브', 13500, originalPrice: 15000)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '비타민D3 5000IU',
        offers: [ShopOffer('쿠팡', 17600), ShopOffer('아이허브', 18900)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '비타민D K2 복합',
        offers: [ShopOffer('올리브영', 12400, originalPrice: 13800), ShopOffer('쿠팡', 13500)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '어린이 비타민D 액상',
        offers: [ShopOffer('쿠팡', 21400)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '비타민D 1000IU 츄어블',
        offers: [ShopOffer('아이허브', 17500), ShopOffer('쿠팡', 16200, originalPrice: 18000)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '고함량 비타민D 180정',
        offers: [ShopOffer('올리브영', 11000), ShopOffer('아이허브', 12600)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '비타민D 칼슘 마그네슘',
        offers: [ShopOffer('올리브영', 16500), ShopOffer('쿠팡', 15700), ShopOffer('아이허브', 14800, originalPrice: 16400)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '비타민D 스프레이',
        offers: [ShopOffer('쿠팡', 18900), ShopOffer('아이허브', 20400)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '식물성 비타민D3',
        offers: [ShopOffer('올리브영', 13800, originalPrice: 15300), ShopOffer('쿠팡', 15000)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '비타민D 오메가3 복합',
        offers: [ShopOffer('아이허브', 21600)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '비타민D3 5000IU 120캡슐',
        offers: [ShopOffer('올리브영', 10500), ShopOffer('쿠팡', 9800, originalPrice: 10600), ShopOffer('아이허브', 11200)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '비타민D K2 90정',
        offers: [ShopOffer('올리브영', 12400), ShopOffer('쿠팡', 12100, originalPrice: 13600), ShopOffer('아이허브', 11600)],
      ),
    ],
  ),
  CatalogCategory(
    name: '멀티비타민',
    group: '영양제',
    products: [
      CatalogProduct(
        id: 'multi_1',
        brand: '센트룸',
        name: '맨 멀티비타민',
        real: true,
        offers: [ShopOffer('올리브영', 20000), ShopOffer('쿠팡', 20000), ShopOffer('아이허브', 20000)],
      ),
      CatalogProduct(
        id: 'multi_2',
        brand: '센트룸',
        name: '우먼 멀티비타민',
        real: true,
        offers: [ShopOffer('올리브영', 20000), ShopOffer('쿠팡', 20000), ShopOffer('아이허브', 20000)],
      ),
      CatalogProduct(
        id: 'multi_3',
        brand: '나우푸드',
        name: '이브 여성용 멀티비타민',
        real: true,
        offers: [ShopOffer('올리브영', 25000), ShopOffer('쿠팡', 25000), ShopOffer('아이허브', 25000)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '종합비타민 90정',
        offers: [ShopOffer('올리브영', 24000), ShopOffer('쿠팡', 22800), ShopOffer('아이허브', 21600, originalPrice: 24000)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '남성 멀티비타민',
        offers: [ShopOffer('쿠팡', 28100), ShopOffer('아이허브', 30300)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '여성 멀티비타민',
        offers: [ShopOffer('올리브영', 19900, originalPrice: 22100), ShopOffer('쿠팡', 21600)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '50+ 시니어 멀티비타민',
        offers: [ShopOffer('쿠팡', 34200)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '임산부 멀티비타민',
        offers: [ShopOffer('아이허브', 27900), ShopOffer('쿠팡', 25900, originalPrice: 28800)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '어린이 멀티비타민 구미',
        offers: [ShopOffer('올리브영', 17700), ShopOffer('아이허브', 20200)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '고함량 멀티비타민 미네랄',
        offers: [ShopOffer('올리브영', 26400), ShopOffer('쿠팡', 25100), ShopOffer('아이허브', 23800, originalPrice: 26400)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '하루 1정 멀티비타민',
        offers: [ShopOffer('쿠팡', 30200), ShopOffer('아이허브', 32600)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '블루베리 멀티비타민',
        offers: [ShopOffer('올리브영', 22100, originalPrice: 24600), ShopOffer('쿠팡', 24000)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '스트레스 멀티비타민 B군',
        offers: [ShopOffer('아이허브', 34600)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '남성 멀티비타민 90정',
        offers: [ShopOffer('올리브영', 19200)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '여성 멀티비타민 90정',
        offers: [ShopOffer('올리브영', 17600), ShopOffer('아이허브', 17300)],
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
        offers: [ShopOffer('올리브영', 13500, originalPrice: 15000, url: 'https://www.oliveyoung.co.kr/store/G.do?goodsNo=A000000132162')],
      ),
      CatalogProduct(
        id: 'ton_2',
        brand: '아누아',
        name: '어성초 77 히알루론산 수분 진정 토너 350ml',
        real: true,
        offers: [ShopOffer('올리브영', 22800, originalPrice: 30500, url: 'https://www.oliveyoung.co.kr/store/goods/getGoodsDetail.do?goodsNo=A000000252696')],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '진정 토너 200ml',
        offers: [ShopOffer('올리브영', 16000), ShopOffer('쿠팡', 15200, originalPrice: 16900)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '수분 토너 패드 70매',
        offers: [ShopOffer('올리브영', 20800)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '필링 토너 AHA BHA',
        offers: [ShopOffer('올리브영', 13200, originalPrice: 14700), ShopOffer('쿠팡', 14400), ShopOffer('아이허브', 15100)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '알로에 진정 토너',
        offers: [ShopOffer('쿠팡', 22800), ShopOffer('아이허브', 21600)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '결 케어 토너 300ml',
        offers: [ShopOffer('올리브영', 19200), ShopOffer('쿠팡', 17300, originalPrice: 19200)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '약산성 토너 150ml',
        offers: [ShopOffer('올리브영', 11800)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '병풀 시카 토너',
        offers: [ShopOffer('쿠팡', 16700, originalPrice: 18600), ShopOffer('올리브영', 17600)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '하이알루론 토너',
        offers: [ShopOffer('올리브영', 22400), ShopOffer('아이허브', 21700)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '쌀 발효 토너',
        offers: [ShopOffer('올리브영', 14700, originalPrice: 16300), ShopOffer('쿠팡', 16000)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '어성초 토너 패드',
        offers: [ShopOffer('쿠팡', 24300)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '약산성 토너 300ml',
        offers: [ShopOffer('올리브영', 14200), ShopOffer('쿠팡', 13700)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '진정 토너패드 70매',
        offers: [ShopOffer('올리브영', 14600), ShopOffer('쿠팡', 13800)],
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
        offers: [ShopOffer('올리브영', 21000), ShopOffer('쿠팡', 21000), ShopOffer('아이허브', 21000)],
      ),
      CatalogProduct(
        id: 'ess_2',
        brand: '설화수',
        name: '윤조에센스 60ml',
        real: true,
        offers: [ShopOffer('올리브영', 98000), ShopOffer('쿠팡', 98000), ShopOffer('아이허브', 98000)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '히알루론산 에센스 50ml',
        offers: [ShopOffer('올리브영', 22000), ShopOffer('쿠팡', 20900, originalPrice: 23200)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '비타민C 에센스 30ml',
        offers: [ShopOffer('올리브영', 28600)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '나이아신아마이드 에센스',
        offers: [ShopOffer('올리브영', 18200, originalPrice: 20200), ShopOffer('쿠팡', 19800), ShopOffer('아이허브', 20800)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '레티놀 에센스',
        offers: [ShopOffer('쿠팡', 31400), ShopOffer('아이허브', 29700)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '진정 앰플 에센스',
        offers: [ShopOffer('올리브영', 26400), ShopOffer('쿠팡', 23800, originalPrice: 26400)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '펩타이드 에센스 40ml',
        offers: [ShopOffer('올리브영', 16200)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '달팽이 에센스',
        offers: [ShopOffer('쿠팡', 23000, originalPrice: 25600), ShopOffer('올리브영', 24200)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '쌀 발효 에센스',
        offers: [ShopOffer('올리브영', 30800), ShopOffer('아이허브', 29900)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '토닝 에센스 50ml',
        offers: [ShopOffer('올리브영', 20200, originalPrice: 22400), ShopOffer('쿠팡', 22000)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '수분 부스팅 에센스',
        offers: [ShopOffer('쿠팡', 33400)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '수분 에센스 100ml',
        offers: [ShopOffer('올리브영', 23600), ShopOffer('쿠팡', 21800, originalPrice: 23900), ShopOffer('아이허브', 24200, originalPrice: 26900)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '퍼스트 에센스 150ml',
        offers: [ShopOffer('올리브영', 25100), ShopOffer('쿠팡', 23500), ShopOffer('아이허브', 23300)],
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
      CatalogProduct(
        id: 'cr_2',
        brand: '라네즈',
        name: '워터뱅크 블루 히알루로닉 크림 50ml',
        real: true,
        offers: [ShopOffer('올리브영', 30000), ShopOffer('쿠팡', 30000), ShopOffer('아이허브', 30000)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '수분크림 50ml',
        offers: [ShopOffer('올리브영', 20000), ShopOffer('쿠팡', 19000, originalPrice: 21100)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '장벽 크림 60ml',
        offers: [ShopOffer('올리브영', 26000)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '시카 크림 50ml',
        offers: [ShopOffer('올리브영', 16600, originalPrice: 18400), ShopOffer('쿠팡', 18000), ShopOffer('아이허브', 18900)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '세라마이드 크림',
        offers: [ShopOffer('쿠팡', 28500), ShopOffer('아이허브', 27000)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '리페어 크림 50ml',
        offers: [ShopOffer('올리브영', 24000), ShopOffer('쿠팡', 21600, originalPrice: 24000)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '나이트 크림 50ml',
        offers: [ShopOffer('올리브영', 14700)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '젤 크림 80ml',
        offers: [ShopOffer('쿠팡', 20900, originalPrice: 23200), ShopOffer('올리브영', 22000)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '진정 수분 크림',
        offers: [ShopOffer('올리브영', 28000), ShopOffer('아이허브', 27200)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '핸드 크림 3종 세트',
        offers: [ShopOffer('올리브영', 18400, originalPrice: 20400), ShopOffer('쿠팡', 20000)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '안티에이징 크림',
        offers: [ShopOffer('쿠팡', 30400)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '장벽 크림 50ml',
        offers: [ShopOffer('아이허브', 25900)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '수분 젤크림 80ml',
        offers: [ShopOffer('올리브영', 32400), ShopOffer('쿠팡', 30000), ShopOffer('아이허브', 35400)],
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
        name: '자작나무 수분 선크림 50ml 기획(+크림 20ml)',
        real: true,
        offers: [ShopOffer('올리브영', 17500, originalPrice: 25000, url: 'https://www.oliveyoung.co.kr/store/goods/getGoodsDetail.do?goodsNo=A000000149135')],
      ),
      CatalogProduct(
        id: 'sun_2',
        brand: '비오레',
        name: 'UV 아쿠아 리치 워터리 에센스 50g',
        real: true,
        offers: [ShopOffer('올리브영', 13000), ShopOffer('쿠팡', 13000), ShopOffer('아이허브', 13000)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '선크림 SPF50+ 50ml',
        offers: [ShopOffer('올리브영', 15000), ShopOffer('쿠팡', 14200, originalPrice: 15800)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '무기자차 선크림',
        offers: [ShopOffer('올리브영', 19500)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '선스틱 18g',
        offers: [ShopOffer('올리브영', 12400, originalPrice: 13800), ShopOffer('쿠팡', 13500), ShopOffer('아이허브', 14200)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '톤업 선크림',
        offers: [ShopOffer('쿠팡', 21400), ShopOffer('아이허브', 20200)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '촉촉 선크림 70ml',
        offers: [ShopOffer('올리브영', 18000), ShopOffer('쿠팡', 16200, originalPrice: 18000)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '워터프루프 선크림',
        offers: [ShopOffer('올리브영', 11000)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '진정 선세럼',
        offers: [ShopOffer('쿠팡', 15700, originalPrice: 17400), ShopOffer('올리브영', 16500)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '쿠션 선크림',
        offers: [ShopOffer('올리브영', 21000), ShopOffer('아이허브', 20400)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '민감성 선크림',
        offers: [ShopOffer('올리브영', 13800, originalPrice: 15300), ShopOffer('쿠팡', 15000)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '데일리 선로션 100ml',
        offers: [ShopOffer('쿠팡', 22800)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '무기자차 선크림 50ml',
        offers: [ShopOffer('올리브영', 18500), ShopOffer('쿠팡', 17300), ShopOffer('아이허브', 16600, originalPrice: 18400)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '톤업 선크림 50ml',
        offers: [ShopOffer('올리브영', 20300), ShopOffer('쿠팡', 22300)],
      ),
    ],
  ),
  CatalogCategory(
    name: '비타민 C',
    group: '영양제',
    products: [
      CatalogProduct(
        id: 'vitc_1',
        brand: '고려은단',
        name: '비타민C 1000',
        real: true,
        offers: [ShopOffer('올리브영', 28000), ShopOffer('쿠팡', 28000), ShopOffer('아이허브', 28000)],
      ),
      CatalogProduct(
        id: 'vitc_2',
        brand: '나우푸드',
        name: 'C-1000 로즈힙 100정',
        real: true,
        offers: [ShopOffer('아이허브', 11717, url: 'https://kr.iherb.com/pr/now-foods-c-1000-with-rose-hips-100-tablets/39672')],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '고함량 비타민C 1000mg 120정',
        offers: [ShopOffer('올리브영', 25800), ShopOffer('아이허브', 23700)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '리포좀 비타민C 60캡슐',
        offers: [ShopOffer('올리브영', 18700), ShopOffer('쿠팡', 20000), ShopOffer('아이허브', 20800)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '저산성 비타민C 90정',
        offers: [ShopOffer('올리브영', 24900), ShopOffer('쿠팡', 21100, originalPrice: 23600), ShopOffer('아이허브', 22000)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '비타민C 아연 복합 60정',
        offers: [ShopOffer('올리브영', 16300), ShopOffer('쿠팡', 16800)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '츄어블 비타민C 100정',
        offers: [ShopOffer('올리브영', 23500), ShopOffer('쿠팡', 26500), ShopOffer('아이허브', 24700, originalPrice: 27000)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '비타민C 로즈힙 90정',
        offers: [ShopOffer('아이허브', 19400)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '분말 비타민C 스틱 30포',
        offers: [ShopOffer('올리브영', 22000), ShopOffer('쿠팡', 24300), ShopOffer('아이허브', 25500)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '에스터 C 90캡슐',
        offers: [ShopOffer('올리브영', 22500, originalPrice: 25600), ShopOffer('쿠팡', 20900, originalPrice: 23800), ShopOffer('아이허브', 24800)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '비타민C 비오틴 60정',
        offers: [ShopOffer('올리브영', 21100), ShopOffer('쿠팡', 21300)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '데일리 비타민C 200정',
        offers: [ShopOffer('쿠팡', 22800), ShopOffer('아이허브', 25800)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '비타민C 1000 200정',
        offers: [ShopOffer('올리브영', 21300), ShopOffer('쿠팡', 19600), ShopOffer('아이허브', 19200)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '젤리 비타민C 30포',
        offers: [ShopOffer('올리브영', 10700, originalPrice: 12200), ShopOffer('쿠팡', 11500), ShopOffer('아이허브', 12000, originalPrice: 13700)],
      ),
    ],
  ),
  CatalogCategory(
    name: '루테인',
    group: '영양제',
    products: [
      CatalogProduct(
        id: 'lut_1',
        brand: '종근당건강',
        name: '아이클리어 루테인 지아잔틴',
        real: true,
        offers: [ShopOffer('올리브영', 26000), ShopOffer('쿠팡', 26000), ShopOffer('아이허브', 26000)],
      ),
      CatalogProduct(
        id: 'lut_2',
        brand: '닥터스베스트',
        name: '루테인 루테맥스 2020 60정',
        real: true,
        offers: [ShopOffer('아이허브', 16203, url: 'https://kr.iherb.com/pr/doctor-s-best-lutein-lutemax-2020-60-softgels/63505')],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '루테인 지아잔틴 30캡슐',
        offers: [ShopOffer('쿠팡', 38400), ShopOffer('아이허브', 36600, originalPrice: 41700)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '눈건강 루테인 20mg 60캡슐',
        offers: [ShopOffer('올리브영', 26900), ShopOffer('쿠팡', 27200, originalPrice: 29600), ShopOffer('아이허브', 24500)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '아스타잔틴 루테인 60캡슐',
        offers: [ShopOffer('올리브영', 24000), ShopOffer('아이허브', 25600)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '빌베리 루테인 90정',
        offers: [ShopOffer('올리브영', 40300), ShopOffer('쿠팡', 34900), ShopOffer('아이허브', 40700)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '마리골드 루테인 120캡슐',
        offers: [ShopOffer('쿠팡', 23800), ShopOffer('아이허브', 24800)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '어린이 아이케어 젤리',
        offers: [ShopOffer('올리브영', 36000)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '루테인 오메가 듀얼 60캡슐',
        offers: [ShopOffer('아이허브', 28100)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '블루라이트 케어 60캡슐',
        offers: [ShopOffer('올리브영', 28200), ShopOffer('쿠팡', 29500, originalPrice: 33300), ShopOffer('아이허브', 30000, originalPrice: 33700)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '저용량 루테인 90캡슐',
        offers: [ShopOffer('아이허브', 30500)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '고함량 루테인 180캡슐',
        offers: [ShopOffer('올리브영', 29400), ShopOffer('쿠팡', 33100, originalPrice: 37200), ShopOffer('아이허브', 29200, originalPrice: 32600)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '루테인 케어 눈영양제 60정',
        offers: [ShopOffer('쿠팡', 30200), ShopOffer('아이허브', 30500)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '루테인 오메가 120캡슐',
        offers: [ShopOffer('올리브영', 22500, originalPrice: 24800), ShopOffer('쿠팡', 24700)],
      ),
    ],
  ),
  CatalogCategory(
    name: '콜라겐',
    group: '영양제',
    products: [
      CatalogProduct(
        id: 'col_1',
        brand: '네오셀',
        name: '슈퍼 콜라겐 + 비타민C',
        real: true,
        offers: [ShopOffer('올리브영', 28000), ShopOffer('쿠팡', 28000), ShopOffer('아이허브', 28000)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '저분자 콜라겐 펩타이드 30포',
        offers: [ShopOffer('올리브영', 24000), ShopOffer('쿠팡', 25600, originalPrice: 27900), ShopOffer('아이허브', 24300)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '어류 콜라겐 스틱 30포',
        offers: [ShopOffer('올리브영', 27700), ShopOffer('쿠팡', 26300), ShopOffer('아이허브', 26900)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '콜라겐 비타민C 분말',
        offers: [ShopOffer('쿠팡', 40200)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '먹는 콜라겐 젤리 14포',
        offers: [ShopOffer('올리브영', 34300, originalPrice: 37700), ShopOffer('쿠팡', 32500)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '엘라스틴 콜라겐 60정',
        offers: [ShopOffer('올리브영', 24900), ShopOffer('쿠팡', 25000, originalPrice: 28100)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '콜라겐 히알루론산 90정',
        offers: [ShopOffer('올리브영', 26200, originalPrice: 28400), ShopOffer('쿠팡', 26700)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '석류 콜라겐 샷 10병',
        offers: [ShopOffer('올리브영', 24800, originalPrice: 27700), ShopOffer('쿠팡', 27900), ShopOffer('아이허브', 24900)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '콜라겐 이너뷰티 60캡슐',
        offers: [ShopOffer('쿠팡', 26300)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '저분자 피쉬콜라겐 200g',
        offers: [ShopOffer('쿠팡', 32000), ShopOffer('아이허브', 30900)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '콜라겐 비오틴 120정',
        offers: [ShopOffer('쿠팡', 29200), ShopOffer('아이허브', 25200)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '콜라겐 부스터 30포',
        offers: [ShopOffer('올리브영', 30600), ShopOffer('쿠팡', 30400, originalPrice: 32900), ShopOffer('아이허브', 30300, originalPrice: 33400)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '콜라겐 스킨 케어 60정',
        offers: [ShopOffer('올리브영', 35200), ShopOffer('아이허브', 30800)],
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
      CatalogProduct(
        id: 'milk_2',
        brand: '닥터스베스트',
        name: '밀크씨슬',
        real: true,
        offers: [ShopOffer('올리브영', 22000), ShopOffer('쿠팡', 22000), ShopOffer('아이허브', 22000)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '실리마린 밀크씨슬 60정',
        offers: [ShopOffer('올리브영', 23900, originalPrice: 26800), ShopOffer('쿠팡', 21400, originalPrice: 23600), ShopOffer('아이허브', 23600)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '밀크씨슬 간케어 90캡슐',
        offers: [ShopOffer('올리브영', 20100), ShopOffer('쿠팡', 21200), ShopOffer('아이허브', 19400, originalPrice: 21900)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '고함량 밀크씨슬 120정',
        offers: [ShopOffer('올리브영', 15800), ShopOffer('쿠팡', 17100), ShopOffer('아이허브', 16200)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '밀크씨슬 아티초크 60정',
        offers: [ShopOffer('올리브영', 26600), ShopOffer('아이허브', 23600)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '간건강 밀크씨슬 30포',
        offers: [ShopOffer('아이허브', 28500, originalPrice: 30800)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '밀크씨슬 비타민B 90정',
        offers: [ShopOffer('올리브영', 28300), ShopOffer('쿠팡', 28900, originalPrice: 31900), ShopOffer('아이허브', 30500)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '실리마린 150mg 180캡슐',
        offers: [ShopOffer('올리브영', 22700), ShopOffer('쿠팡', 26100), ShopOffer('아이허브', 25600)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '데일리 간케어 60정',
        offers: [ShopOffer('올리브영', 20600, originalPrice: 23300), ShopOffer('쿠팡', 21500, originalPrice: 23500)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '밀크씨슬 울금 90정',
        offers: [ShopOffer('올리브영', 29200), ShopOffer('아이허브', 29900)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '밀크씨슬 분말 스틱',
        offers: [ShopOffer('올리브영', 25200, originalPrice: 27200), ShopOffer('쿠팡', 26400), ShopOffer('아이허브', 24400, originalPrice: 27200)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '밀크씨슬 간케어 플러스 60정',
        offers: [ShopOffer('올리브영', 14400), ShopOffer('쿠팡', 15600, originalPrice: 17600)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '실리마린 프리미엄 90정',
        offers: [ShopOffer('올리브영', 14800, originalPrice: 16400), ShopOffer('쿠팡', 15400)],
      ),
    ],
  ),
  CatalogCategory(
    name: '칼슘',
    group: '영양제',
    products: [
      CatalogProduct(
        id: 'cal_1',
        brand: '솔가',
        name: '칼슘 마그네슘 시트레이트',
        real: true,
        offers: [ShopOffer('올리브영', 25000), ShopOffer('쿠팡', 25000), ShopOffer('아이허브', 25000)],
      ),
      CatalogProduct(
        id: 'cal_2',
        brand: '나우푸드',
        name: '칼슘 & 마그네슘 250정',
        real: true,
        offers: [ShopOffer('아이허브', 17653, url: 'https://kr.iherb.com/pr/now-foods-calcium-magnesium-250-tablets/453')],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '칼슘 마그네슘 비타민D 120정',
        offers: [ShopOffer('올리브영', 27600), ShopOffer('쿠팡', 27700)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '해조칼슘 90정',
        offers: [ShopOffer('올리브영', 15700, originalPrice: 17000), ShopOffer('쿠팡', 17300), ShopOffer('아이허브', 17600)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '뼈튼튼 칼슘 60정',
        offers: [ShopOffer('올리브영', 20500, originalPrice: 22200), ShopOffer('쿠팡', 19500, originalPrice: 22200)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '어린이 칼슘 츄어블',
        offers: [ShopOffer('올리브영', 18600, originalPrice: 20700), ShopOffer('쿠팡', 18300), ShopOffer('아이허브', 17200)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '칼슘 K2 90캡슐',
        offers: [ShopOffer('올리브영', 25600, originalPrice: 28800)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '고함량 칼슘 180정',
        offers: [ShopOffer('쿠팡', 18100), ShopOffer('아이허브', 16900, originalPrice: 18400)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '액상 칼슘 30포',
        offers: [ShopOffer('쿠팡', 23100), ShopOffer('아이허브', 24100, originalPrice: 26700)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '칼슘 아연 60정',
        offers: [ShopOffer('쿠팡', 15900, originalPrice: 18100), ShopOffer('아이허브', 16300)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '데일리 칼슘 100정',
        offers: [ShopOffer('올리브영', 19200, originalPrice: 21300), ShopOffer('쿠팡', 20200, originalPrice: 22800)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '식물성 칼슘 120캡슐',
        offers: [ShopOffer('올리브영', 27600), ShopOffer('쿠팡', 26800)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '칼슘 D 120정',
        offers: [ShopOffer('올리브영', 16500), ShopOffer('쿠팡', 18200, originalPrice: 20400), ShopOffer('아이허브', 17000)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '뼈엔 칼슘 마그네슘 90정',
        offers: [ShopOffer('올리브영', 13700), ShopOffer('쿠팡', 12600, originalPrice: 14200), ShopOffer('아이허브', 11900)],
      ),
    ],
  ),
  CatalogCategory(
    name: '클렌징',
    group: '화장품',
    products: [
      CatalogProduct(
        id: 'cl_1',
        brand: 'DHC',
        name: '딥 클렌징 오일 200ml',
        real: true,
        offers: [ShopOffer('올리브영', 29000), ShopOffer('쿠팡', 29000), ShopOffer('아이허브', 29000)],
      ),
      CatalogProduct(
        id: 'cl_2',
        brand: '바닐라코',
        name: '클린 잇 제로 오리지널 클렌징 밤 100ml',
        real: true,
        offers: [ShopOffer('올리브영', 14800, originalPrice: 20000, url: 'https://www.oliveyoung.co.kr/store/goods/getGoodsDetail.do?goodsNo=A000000202675')],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '저자극 클렌징 폼 150ml',
        offers: [ShopOffer('올리브영', 22400, originalPrice: 25000), ShopOffer('쿠팡', 20600, originalPrice: 23100), ShopOffer('아이허브', 21200)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '약산성 클렌징 젤 200ml',
        offers: [ShopOffer('올리브영', 19900), ShopOffer('쿠팡', 21000, originalPrice: 23800), ShopOffer('아이허브', 20500)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '딥 클렌징 오일 200ml',
        offers: [ShopOffer('올리브영', 15200, originalPrice: 16700), ShopOffer('아이허브', 15800)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '클렌징 밤 100ml',
        offers: [ShopOffer('쿠팡', 10700), ShopOffer('아이허브', 11000, originalPrice: 11900)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '클렌징 워터 500ml',
        offers: [ShopOffer('올리브영', 16900, originalPrice: 19300)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '모공 클렌징 폼 120ml',
        offers: [ShopOffer('쿠팡', 13800), ShopOffer('아이허브', 13500, originalPrice: 15100)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '마일드 클렌징 밀크 200ml',
        offers: [ShopOffer('쿠팡', 19200)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '립앤아이 리무버 100ml',
        offers: [ShopOffer('쿠팡', 13900), ShopOffer('아이허브', 14600)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '효소 클렌징 파우더 70g',
        offers: [ShopOffer('올리브영', 22400), ShopOffer('쿠팡', 20600), ShopOffer('아이허브', 20100, originalPrice: 22400)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '진정 클렌징 폼 180ml',
        offers: [ShopOffer('쿠팡', 19200), ShopOffer('아이허브', 16300, originalPrice: 18000)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '약산성 클렌징 오일 150ml',
        offers: [ShopOffer('쿠팡', 18500, originalPrice: 20700), ShopOffer('아이허브', 17700)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '클렌징 티슈 60매',
        offers: [ShopOffer('쿠팡', 12200)],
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
        name: '에센셜 마스크팩 10매(7종 택1)',
        real: true,
        offers: [ShopOffer('올리브영', 10000, originalPrice: 20000, url: 'https://www.oliveyoung.co.kr/store/goods/getGoodsDetail.do?goodsNo=A000000160736')],
      ),
      CatalogProduct(
        id: 'mk_2',
        brand: '메디힐',
        name: 'N.M.F 아쿠아링 앰플 마스크 10매',
        real: true,
        offers: [ShopOffer('올리브영', 13000), ShopOffer('쿠팡', 13000), ShopOffer('아이허브', 13000)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '수분 마스크팩 10매',
        offers: [ShopOffer('올리브영', 12300), ShopOffer('아이허브', 12800)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '진정 시트 마스크 5매',
        offers: [ShopOffer('쿠팡', 11100, originalPrice: 12400), ShopOffer('아이허브', 11000, originalPrice: 11900)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '히알루론산 마스크 10매',
        offers: [ShopOffer('아이허브', 12900, originalPrice: 14600)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '모공 케어 마스크 5매',
        offers: [ShopOffer('쿠팡', 6900), ShopOffer('아이허브', 7700)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '탄력 마스크팩 5매',
        offers: [ShopOffer('올리브영', 7800), ShopOffer('쿠팡', 8000), ShopOffer('아이허브', 7500, originalPrice: 8400)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '콜라겐 마스크 10매',
        offers: [ShopOffer('올리브영', 9700), ShopOffer('쿠팡', 9700, originalPrice: 10400), ShopOffer('아이허브', 9100)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '블레미시 진정 마스크 10매',
        offers: [ShopOffer('올리브영', 12300, originalPrice: 14100), ShopOffer('쿠팡', 12400, originalPrice: 14200), ShopOffer('아이허브', 12900)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '브라이트닝 마스크 5매',
        offers: [ShopOffer('쿠팡', 14000), ShopOffer('아이허브', 14800, originalPrice: 16100)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '워시오프 팩 100ml',
        offers: [ShopOffer('올리브영', 6800), ShopOffer('아이허브', 7700)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '슬리핑 마스크 80ml',
        offers: [ShopOffer('아이허브', 14600)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '진정 마스크팩 20매',
        offers: [ShopOffer('올리브영', 12100, originalPrice: 13500)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '수분 앰플 마스크 10매',
        offers: [ShopOffer('올리브영', 12300), ShopOffer('쿠팡', 12100, originalPrice: 13500), ShopOffer('아이허브', 11100)],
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
        name: '마다가스카르 센텔라 앰플 100ml 대용량',
        real: true,
        offers: [ShopOffer('올리브영', 22100, originalPrice: 26000, url: 'https://www.oliveyoung.co.kr/store/goods/getGoodsDetail.do?goodsNo=A000000255430')],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '비타민 앰플 30ml',
        offers: [ShopOffer('쿠팡', 23300), ShopOffer('아이허브', 22400)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '히알루론산 세럼 50ml',
        offers: [ShopOffer('올리브영', 28800)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '나이아신아마이드 앰플 30ml',
        offers: [ShopOffer('올리브영', 32200), ShopOffer('쿠팡', 35100), ShopOffer('아이허브', 36800)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '레티놀 세럼 30ml',
        offers: [ShopOffer('올리브영', 25100), ShopOffer('아이허브', 27500)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '시카 진정 앰플 50ml',
        offers: [ShopOffer('올리브영', 17900, originalPrice: 19800), ShopOffer('쿠팡', 17400), ShopOffer('아이허브', 16900, originalPrice: 19400)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '펩타이드 세럼 30ml',
        offers: [ShopOffer('올리브영', 21500, originalPrice: 24500), ShopOffer('쿠팡', 22300), ShopOffer('아이허브', 21600)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '캐비어 에센스 앰플 30ml',
        offers: [ShopOffer('쿠팡', 19300, originalPrice: 20900)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '트러블 케어 세럼 40ml',
        offers: [ShopOffer('올리브영', 24100), ShopOffer('쿠팡', 25500), ShopOffer('아이허브', 24500)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '수분 부스팅 세럼 50ml',
        offers: [ShopOffer('올리브영', 24000, originalPrice: 26800), ShopOffer('쿠팡', 22700)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '브라이트닝 앰플 30ml',
        offers: [ShopOffer('아이허브', 18500, originalPrice: 20100)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '시카 앰플 50ml',
        offers: [ShopOffer('아이허브', 24400, originalPrice: 27400)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '히알루론 앰플 100ml',
        offers: [ShopOffer('올리브영', 23900), ShopOffer('쿠팡', 24200)],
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
      CatalogProduct(
        brand: '벨루아',
        name: '촉촉 립밤 4g',
        offers: [ShopOffer('올리브영', 6200, originalPrice: 6800), ShopOffer('쿠팡', 5800, originalPrice: 6600), ShopOffer('아이허브', 5400)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '틴티드 립밤 3.5g',
        offers: [ShopOffer('쿠팡', 8800)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '립 슬리핑 마스크 20g',
        offers: [ShopOffer('올리브영', 11100, originalPrice: 12000), ShopOffer('쿠팡', 10500, originalPrice: 11300), ShopOffer('아이허브', 10500, originalPrice: 12000)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '무향 립밤 10g',
        offers: [ShopOffer('올리브영', 11700, originalPrice: 12900), ShopOffer('쿠팡', 10700, originalPrice: 11800), ShopOffer('아이허브', 11700)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: 'SPF 립 프로텍터 4g',
        offers: [ShopOffer('올리브영', 6400), ShopOffer('아이허브', 6600)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '립 에센스 7ml',
        offers: [ShopOffer('올리브영', 6400), ShopOffer('쿠팡', 6200), ShopOffer('아이허브', 5800)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '꿀 립 스크럽 12g',
        offers: [ShopOffer('올리브영', 8900), ShopOffer('쿠팡', 8800)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '글로우 립 오일 5ml',
        offers: [ShopOffer('올리브영', 11100), ShopOffer('쿠팡', 10400), ShopOffer('아이허브', 10500, originalPrice: 11800)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '딥 모이스처 립밤 3.2g',
        offers: [ShopOffer('올리브영', 12300), ShopOffer('쿠팡', 13200)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '저자극 립 세럼 8ml',
        offers: [ShopOffer('올리브영', 5500), ShopOffer('쿠팡', 5600), ShopOffer('아이허브', 5500)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '립 트리트먼트 12g',
        offers: [ShopOffer('올리브영', 10600), ShopOffer('쿠팡', 11400, originalPrice: 12900), ShopOffer('아이허브', 10100)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '립 세럼 마스크 9g',
        offers: [ShopOffer('올리브영', 8000, originalPrice: 9000), ShopOffer('아이허브', 9400, originalPrice: 10400)],
      ),
    ],
  ),
  CatalogCategory(
    name: '바디로션',
    group: '화장품',
    products: [
      CatalogProduct(
        id: 'bl_1',
        brand: '세타필',
        name: '모이스춰라이징 로션 591ml',
        real: true,
        offers: [ShopOffer('올리브영', 25000), ShopOffer('쿠팡', 25000), ShopOffer('아이허브', 25000)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '수분 바디로션 400ml',
        offers: [ShopOffer('올리브영', 17200), ShopOffer('쿠팡', 18300, originalPrice: 20200), ShopOffer('아이허브', 17800)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '시어버터 바디크림 300ml',
        offers: [ShopOffer('쿠팡', 18000), ShopOffer('아이허브', 15700)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '약산성 바디워시 500ml',
        offers: [ShopOffer('쿠팡', 21200), ShopOffer('아이허브', 21600)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '바디 오일 150ml',
        offers: [ShopOffer('올리브영', 16000)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '보디 에센스 250ml',
        offers: [ShopOffer('쿠팡', 23100), ShopOffer('아이허브', 22000)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '핸드크림 50ml 3입',
        offers: [ShopOffer('올리브영', 11300, originalPrice: 12300), ShopOffer('쿠팡', 10900)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '각질 케어 바디 스크럽',
        offers: [ShopOffer('올리브영', 19600), ShopOffer('쿠팡', 18900), ShopOffer('아이허브', 20000, originalPrice: 22500)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '진정 바디 젤 300ml',
        offers: [ShopOffer('올리브영', 20900, originalPrice: 23300), ShopOffer('쿠팡', 20300), ShopOffer('아이허브', 20300)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '퍼퓸 바디미스트 100ml',
        offers: [ShopOffer('올리브영', 23700, originalPrice: 25900), ShopOffer('쿠팡', 21000), ShopOffer('아이허브', 22200)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '건성용 바디밤 200ml',
        offers: [ShopOffer('올리브영', 19500, originalPrice: 21600), ShopOffer('쿠팡', 17800, originalPrice: 19800), ShopOffer('아이허브', 19200, originalPrice: 21000)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '보습 바디로션 500ml',
        offers: [ShopOffer('올리브영', 25100), ShopOffer('쿠팡', 23000)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '수분 바디 젤 300ml',
        offers: [ShopOffer('올리브영', 13800, originalPrice: 14900), ShopOffer('쿠팡', 12800), ShopOffer('아이허브', 12500)],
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
      CatalogProduct(
        brand: '포레스타',
        name: '비타민B 콤플렉스 90정',
        offers: [ShopOffer('올리브영', 20200, originalPrice: 23100), ShopOffer('쿠팡', 18700)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '활성 비타민B 60캡슐',
        offers: [ShopOffer('쿠팡', 22300, originalPrice: 25100), ShopOffer('아이허브', 22500)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '고함량 비타민B 120정',
        offers: [ShopOffer('쿠팡', 16300), ShopOffer('아이허브', 15600, originalPrice: 17500)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '비타민B 아연 60정',
        offers: [ShopOffer('올리브영', 19600), ShopOffer('아이허브', 21100)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '메가도스 비타민B 100정',
        offers: [ShopOffer('올리브영', 22900), ShopOffer('쿠팡', 20500)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '액티브 B 컴플렉스 90캡슐',
        offers: [ShopOffer('올리브영', 12900, originalPrice: 14400), ShopOffer('쿠팡', 11500), ShopOffer('아이허브', 12200)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '비타민B12 메틸 60정',
        offers: [ShopOffer('올리브영', 20500), ShopOffer('쿠팡', 21100), ShopOffer('아이허브', 19700)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '엽산 B 케어 90정',
        offers: [ShopOffer('올리브영', 18600), ShopOffer('아이허브', 17600, originalPrice: 20000)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '데일리 비타민B 180정',
        offers: [ShopOffer('올리브영', 23400, originalPrice: 25300), ShopOffer('쿠팡', 21700, originalPrice: 24600), ShopOffer('아이허브', 24800, originalPrice: 27200)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '저자극 비타민B 60정',
        offers: [ShopOffer('쿠팡', 21400), ShopOffer('아이허브', 21400)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '비타민B 마그네슘 90정',
        offers: [ShopOffer('올리브영', 14800)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '포커스 비타민B 60캡슐',
        offers: [ShopOffer('올리브영', 19800), ShopOffer('쿠팡', 19300, originalPrice: 21400)],
      ),
    ],
  ),
  CatalogCategory(
    name: '홍삼',
    group: '영양제',
    products: [
      CatalogProduct(
        id: 'gin_1',
        brand: '정관장',
        name: '홍삼정 에브리타임',
        real: true,
        offers: [ShopOffer('올리브영', 50000), ShopOffer('쿠팡', 50000), ShopOffer('아이허브', 50000)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '6년근 홍삼정 스틱 30포',
        offers: [ShopOffer('올리브영', 51200, originalPrice: 56000), ShopOffer('쿠팡', 56900)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '홍삼 농축액 240g',
        offers: [ShopOffer('올리브영', 64300), ShopOffer('쿠팡', 55000), ShopOffer('아이허브', 62400)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '홍삼 침출액 20병',
        offers: [ShopOffer('올리브영', 45100), ShopOffer('아이허브', 49200)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '홍삼 캡슐 90정',
        offers: [ShopOffer('쿠팡', 33900), ShopOffer('아이허브', 33200)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '홍삼 젤리 30포',
        offers: [ShopOffer('올리브영', 42200)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '어린이 홍삼 스틱 30포',
        offers: [ShopOffer('쿠팡', 58300), ShopOffer('아이허브', 55000)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '진세노사이드 홍삼 60정',
        offers: [ShopOffer('올리브영', 53000), ShopOffer('쿠팡', 46300), ShopOffer('아이허브', 47300, originalPrice: 51800)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '홍삼 콜라겐 30포',
        offers: [ShopOffer('올리브영', 55100), ShopOffer('쿠팡', 60400, originalPrice: 65700)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '홍삼 분말 스틱 60포',
        offers: [ShopOffer('올리브영', 61500), ShopOffer('쿠팡', 60600, originalPrice: 68600), ShopOffer('아이허브', 55300)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '데일리 홍삼 앰플 10병',
        offers: [ShopOffer('올리브영', 52100), ShopOffer('쿠팡', 49200)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '홍삼 비타민 60정',
        offers: [ShopOffer('아이허브', 31900)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '한뿌리 홍삼 스틱 30포',
        offers: [ShopOffer('올리브영', 32600, originalPrice: 35800), ShopOffer('쿠팡', 29600), ShopOffer('아이허브', 34000)],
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
      CatalogProduct(
        id: 'q10_2',
        brand: '나우푸드',
        name: 'CoQ10 100mg',
        real: true,
        offers: [ShopOffer('올리브영', 22000), ShopOffer('쿠팡', 22000), ShopOffer('아이허브', 22000)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '코엔자임Q10 100mg 60캡슐',
        offers: [ShopOffer('올리브영', 38000), ShopOffer('쿠팡', 33600, originalPrice: 37400)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '유비퀴놀 코큐텐 30캡슐',
        offers: [ShopOffer('쿠팡', 26100, originalPrice: 29400)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '고함량 코큐텐 90캡슐',
        offers: [ShopOffer('올리브영', 36800, originalPrice: 40500), ShopOffer('쿠팡', 37500), ShopOffer('아이허브', 36300)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '코큐텐 오메가3 60캡슐',
        offers: [ShopOffer('올리브영', 22400), ShopOffer('쿠팡', 19600, originalPrice: 21300), ShopOffer('아이허브', 20900)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '코큐텐 비타민E 60캡슐',
        offers: [ShopOffer('올리브영', 36800, originalPrice: 41200)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '항산화 코큐텐 120캡슐',
        offers: [ShopOffer('올리브영', 25500), ShopOffer('쿠팡', 28600), ShopOffer('아이허브', 25700)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '수용성 코큐텐 60정',
        offers: [ShopOffer('올리브영', 36400), ShopOffer('쿠팡', 40300, originalPrice: 45200)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '코큐텐 마그네슘 60캡슐',
        offers: [ShopOffer('올리브영', 30400, originalPrice: 33800)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '데일리 코큐텐 90정',
        offers: [ShopOffer('올리브영', 21600, originalPrice: 23700), ShopOffer('아이허브', 22600)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '프리미엄 코큐텐 60캡슐',
        offers: [ShopOffer('쿠팡', 28400, originalPrice: 31000)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '코큐텐 루테인 90캡슐',
        offers: [ShopOffer('올리브영', 30300), ShopOffer('쿠팡', 30500), ShopOffer('아이허브', 30700)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '액티브 코큐텐 180캡슐',
        offers: [ShopOffer('올리브영', 26300), ShopOffer('쿠팡', 25400), ShopOffer('아이허브', 25900)],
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
      CatalogProduct(
        brand: '노바리프',
        name: '글루코사민 콘드로이틴 120정',
        offers: [ShopOffer('올리브영', 24300), ShopOffer('쿠팡', 22700, originalPrice: 25100), ShopOffer('아이허브', 24400)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '관절 케어 MSM 90정',
        offers: [ShopOffer('올리브영', 38000), ShopOffer('아이허브', 43900, originalPrice: 50000)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '보스웰리아 관절 60정',
        offers: [ShopOffer('올리브영', 48100), ShopOffer('쿠팡', 45300), ShopOffer('아이허브', 46900)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '글루코사민 1500mg 180정',
        offers: [ShopOffer('올리브영', 42200, originalPrice: 47400), ShopOffer('쿠팡', 44700, originalPrice: 50700), ShopOffer('아이허브', 41500, originalPrice: 45100)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '관절 연골 케어 60정',
        offers: [ShopOffer('올리브영', 21500, originalPrice: 23800), ShopOffer('쿠팡', 20700, originalPrice: 23300), ShopOffer('아이허브', 24100)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '초록입홍합 관절 60캡슐',
        offers: [ShopOffer('쿠팡', 43900), ShopOffer('아이허브', 45400)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: 'N-아세틸 글루코사민 90정',
        offers: [ShopOffer('올리브영', 27900), ShopOffer('쿠팡', 29800, originalPrice: 33200), ShopOffer('아이허브', 28600)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '관절 칼슘 120정',
        offers: [ShopOffer('올리브영', 20000)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '콘드로이친 MSM 180정',
        offers: [ShopOffer('올리브영', 31200), ShopOffer('쿠팡', 32600), ShopOffer('아이허브', 32300, originalPrice: 36300)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '데일리 관절 케어 60정',
        offers: [ShopOffer('쿠팡', 23500), ShopOffer('아이허브', 26200, originalPrice: 29000)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '무릎 케어 글루코사민 90정',
        offers: [ShopOffer('올리브영', 22700), ShopOffer('쿠팡', 24000, originalPrice: 25900), ShopOffer('아이허브', 23700, originalPrice: 26700)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '관절 오메가 60캡슐',
        offers: [ShopOffer('올리브영', 39000), ShopOffer('아이허브', 39400, originalPrice: 44200)],
      ),
    ],
  ),
  CatalogCategory(
    name: '아이크림',
    group: '화장품',
    products: [
      CatalogProduct(
        id: 'eye_1',
        brand: '키엘',
        name: '아보카도 아이크림 14g',
        real: true,
        offers: [ShopOffer('올리브영', 42000), ShopOffer('쿠팡', 42000), ShopOffer('아이허브', 42000)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '펩타이드 아이크림 30ml',
        offers: [ShopOffer('올리브영', 26800), ShopOffer('쿠팡', 25400), ShopOffer('아이허브', 26500)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '레티놀 아이크림 20ml',
        offers: [ShopOffer('올리브영', 37100), ShopOffer('쿠팡', 34000)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '카페인 아이패치 60매',
        offers: [ShopOffer('올리브영', 25200, originalPrice: 28200), ShopOffer('아이허브', 28000)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '탄력 아이 세럼 15ml',
        offers: [ShopOffer('올리브영', 23400), ShopOffer('아이허브', 25400, originalPrice: 27700)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '수분 아이크림 25ml',
        offers: [ShopOffer('아이허브', 28000)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '다크서클 아이크림 15ml',
        offers: [ShopOffer('쿠팡', 38600, originalPrice: 43100)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '시카 아이밤 10g',
        offers: [ShopOffer('올리브영', 33200), ShopOffer('쿠팡', 34900), ShopOffer('아이허브', 33300, originalPrice: 35900)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '브라이트닝 아이 세럼 20ml',
        offers: [ShopOffer('올리브영', 24800), ShopOffer('쿠팡', 23700), ShopOffer('아이허브', 27100, originalPrice: 30800)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '주름 케어 아이크림 30ml',
        offers: [ShopOffer('올리브영', 33200), ShopOffer('쿠팡', 32400, originalPrice: 36400), ShopOffer('아이허브', 35300)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '쿨링 아이 스틱 7g',
        offers: [ShopOffer('올리브영', 30900), ShopOffer('쿠팡', 27000), ShopOffer('아이허브', 28300, originalPrice: 30900)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '나이트 아이 마스크 30매',
        offers: [ShopOffer('올리브영', 23700, originalPrice: 25700)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '히알루론 아이젤 25ml',
        offers: [ShopOffer('쿠팡', 29000, originalPrice: 32100), ShopOffer('아이허브', 27900)],
      ),
    ],
  ),
  CatalogCategory(
    name: '쿠션',
    group: '화장품',
    products: [
      CatalogProduct(
        id: 'cu_1',
        brand: '클리오',
        name: '킬커버 파운웨어 쿠션',
        real: true,
        offers: [ShopOffer('올리브영', 28000), ShopOffer('쿠팡', 28000), ShopOffer('아이허브', 28000)],
      ),
      CatalogProduct(
        id: 'cu_2',
        brand: '라네즈',
        name: '네오 쿠션 글로우',
        real: true,
        offers: [ShopOffer('올리브영', 35000), ShopOffer('쿠팡', 35000), ShopOffer('아이허브', 35000)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '커버 쿠션 15g 본품+리필',
        offers: [ShopOffer('올리브영', 25300, originalPrice: 28200), ShopOffer('아이허브', 22200, originalPrice: 25300)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '글로우 쿠션 13호',
        offers: [ShopOffer('올리브영', 17300, originalPrice: 19400), ShopOffer('쿠팡', 17600, originalPrice: 20200), ShopOffer('아이허브', 19400)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '세미매트 쿠션 21호',
        offers: [ShopOffer('아이허브', 22200)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '톤업 쿠션 15g',
        offers: [ShopOffer('아이허브', 20200)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '촉촉 쿠션 15g 리필',
        offers: [ShopOffer('올리브영', 31100), ShopOffer('쿠팡', 32700), ShopOffer('아이허브', 36300)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '파운데이션 쿠션 SPF50',
        offers: [ShopOffer('올리브영', 32800, originalPrice: 36800), ShopOffer('쿠팡', 28200, originalPrice: 30800)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '피부 보정 쿠션 23호',
        offers: [ShopOffer('올리브영', 15900), ShopOffer('아이허브', 16500)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '수분 쿠션 15g',
        offers: [ShopOffer('아이허브', 21100)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '저자극 쿠션 13호',
        offers: [ShopOffer('쿠팡', 21500), ShopOffer('아이허브', 23200, originalPrice: 25100)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '블러 쿠션 15g',
        offers: [ShopOffer('아이허브', 19900, originalPrice: 22800)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '롱웨어 쿠션 21호',
        offers: [ShopOffer('올리브영', 23700), ShopOffer('쿠팡', 25200), ShopOffer('아이허브', 23500)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '핑크 톤 쿠션 15g',
        offers: [ShopOffer('올리브영', 16800), ShopOffer('쿠팡', 17900)],
      ),
    ],
  ),
  CatalogCategory(
    name: '샴푸',
    group: '화장품',
    products: [
      CatalogProduct(
        id: 'sh_1',
        brand: '려',
        name: '자양윤모 샴푸 400ml',
        real: true,
        offers: [ShopOffer('올리브영', 17000), ShopOffer('쿠팡', 17000), ShopOffer('아이허브', 17000)],
      ),
      CatalogProduct(
        id: 'sh_2',
        brand: '닥터포헤어',
        name: '폴리젠 샴푸',
        real: true,
        offers: [ShopOffer('올리브영', 20000), ShopOffer('쿠팡', 20000), ShopOffer('아이허브', 20000)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '약산성 샴푸 500ml',
        offers: [ShopOffer('올리브영', 19200), ShopOffer('쿠팡', 19700, originalPrice: 22400), ShopOffer('아이허브', 17800, originalPrice: 20100)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '탈모 증상 케어 샴푸 400ml',
        offers: [ShopOffer('쿠팡', 20200), ShopOffer('아이허브', 19500, originalPrice: 21500)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '두피 쿨링 샴푸 500ml',
        offers: [ShopOffer('쿠팡', 21300, originalPrice: 23000)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '단백질 샴푸 300ml',
        offers: [ShopOffer('아이허브', 14900)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '볼륨 샴푸 520ml',
        offers: [ShopOffer('올리브영', 19500), ShopOffer('쿠팡', 20600), ShopOffer('아이허브', 20300, originalPrice: 23300)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '지성 두피 샴푸 500ml',
        offers: [ShopOffer('아이허브', 9600, originalPrice: 10800)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '민감 두피 샴푸 400ml',
        offers: [ShopOffer('올리브영', 13400), ShopOffer('쿠팡', 14700)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '손상 케어 샴푸 500ml',
        offers: [ShopOffer('올리브영', 19100), ShopOffer('쿠팡', 20700)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '비듬 케어 샴푸 400ml',
        offers: [ShopOffer('올리브영', 14100), ShopOffer('쿠팡', 14700, originalPrice: 16700), ShopOffer('아이허브', 14700)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '헤어 트리트먼트 250ml',
        offers: [ShopOffer('올리브영', 13000), ShopOffer('쿠팡', 12500), ShopOffer('아이허브', 13500)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '무실리콘 샴푸 500ml',
        offers: [ShopOffer('쿠팡', 12200, originalPrice: 13700), ShopOffer('아이허브', 12600)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '컨디셔너 500ml',
        offers: [ShopOffer('올리브영', 10500), ShopOffer('아이허브', 10400)],
      ),
    ],
  ),
  CatalogCategory(
    name: '헤어에센스',
    group: '화장품',
    products: [
      CatalogProduct(
        id: 'hr_1',
        brand: '미장센',
        name: '퍼펙트 세럼 오리지널 80ml',
        real: true,
        offers: [ShopOffer('올리브영', 9000), ShopOffer('쿠팡', 9000), ShopOffer('아이허브', 9000)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '헤어 오일 에센스 100ml',
        offers: [ShopOffer('올리브영', 13600, originalPrice: 15500), ShopOffer('쿠팡', 14400, originalPrice: 16200), ShopOffer('아이허브', 13300)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '헤어 세럼 80ml',
        offers: [ShopOffer('올리브영', 9700)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '열 보호 에센스 120ml',
        offers: [ShopOffer('올리브영', 19600), ShopOffer('쿠팡', 19400), ShopOffer('아이허브', 21300, originalPrice: 23200)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '손상 모발 에센스 100ml',
        offers: [ShopOffer('올리브영', 12300), ShopOffer('쿠팡', 10500), ShopOffer('아이허브', 12000)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '헤어 미스트 150ml',
        offers: [ShopOffer('올리브영', 20200, originalPrice: 22800), ShopOffer('쿠팡', 22100), ShopOffer('아이허브', 20300, originalPrice: 22600)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '실크 헤어 에센스 70ml',
        offers: [ShopOffer('올리브영', 15400, originalPrice: 17600), ShopOffer('쿠팡', 14700), ShopOffer('아이허브', 14000)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '컬 케어 에센스 100ml',
        offers: [ShopOffer('올리브영', 16600), ShopOffer('쿠팡', 18000, originalPrice: 19900), ShopOffer('아이허브', 17300)],
      ),
      CatalogProduct(
        brand: '모노리아',
        name: '두피 앰플 15ml 4입',
        offers: [ShopOffer('올리브영', 10400, originalPrice: 11300), ShopOffer('아이허브', 9600)],
      ),
      CatalogProduct(
        brand: '하이엘',
        name: '헤어 팩 200ml',
        offers: [ShopOffer('올리브영', 15200), ShopOffer('쿠팡', 14300), ShopOffer('아이허브', 14800, originalPrice: 16100)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '노워시 트리트먼트 150ml',
        offers: [ShopOffer('올리브영', 21600), ShopOffer('쿠팡', 23300), ShopOffer('아이허브', 23800, originalPrice: 26400)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '윤기 헤어 오일 70ml',
        offers: [ShopOffer('올리브영', 14400), ShopOffer('쿠팡', 15300), ShopOffer('아이허브', 16100)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '향기 헤어 퍼퓸 80ml',
        offers: [ShopOffer('올리브영', 13300, originalPrice: 15000), ShopOffer('아이허브', 14100)],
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
      CatalogProduct(
        id: 'ti_2',
        brand: '페리페라',
        name: '잉크 무드 글로이 틴트',
        real: true,
        offers: [ShopOffer('올리브영', 9000), ShopOffer('쿠팡', 9000), ShopOffer('아이허브', 9000)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '워터 틴트 4g',
        offers: [ShopOffer('올리브영', 9400, originalPrice: 10300), ShopOffer('아이허브', 7900)],
      ),
      CatalogProduct(
        brand: '세르뎀',
        name: '벨벳 틴트 3.5g',
        offers: [ShopOffer('올리브영', 10200, originalPrice: 11000), ShopOffer('쿠팡', 11600), ShopOffer('아이허브', 10000)],
      ),
      CatalogProduct(
        brand: '리노바',
        name: '글로시 틴트 4.5g',
        offers: [ShopOffer('올리브영', 8400), ShopOffer('쿠팡', 8200, originalPrice: 9100), ShopOffer('아이허브', 8500)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '듀이 립틴트 4g',
        offers: [ShopOffer('쿠팡', 11000, originalPrice: 12300), ShopOffer('아이허브', 11500)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '매트 립 틴트 3.8g',
        offers: [ShopOffer('쿠팡', 11000), ShopOffer('아이허브', 9900)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '립 블러 틴트 4g',
        offers: [ShopOffer('올리브영', 14500), ShopOffer('쿠팡', 13000, originalPrice: 14800), ShopOffer('아이허브', 13000)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '젤리 틴트 3.2g',
        offers: [ShopOffer('올리브영', 6900), ShopOffer('쿠팡', 7100), ShopOffer('아이허브', 7600)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '촉촉 립 틴트 4g',
        offers: [ShopOffer('올리브영', 6000, originalPrice: 6600), ShopOffer('쿠팡', 6200), ShopOffer('아이허브', 5900, originalPrice: 6400)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '투명 립 글로스 5g',
        offers: [ShopOffer('올리브영', 11100), ShopOffer('아이허브', 11100, originalPrice: 12100)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '립 라이너 0.3g',
        offers: [ShopOffer('올리브영', 8400, originalPrice: 9400), ShopOffer('쿠팡', 8400), ShopOffer('아이허브', 7700, originalPrice: 8500)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '데일리 립스틱 3.5g',
        offers: [ShopOffer('올리브영', 9900), ShopOffer('쿠팡', 9700)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '립 오일 틴트 4.5g',
        offers: [ShopOffer('올리브영', 10600), ShopOffer('쿠팡', 11700, originalPrice: 12800), ShopOffer('아이허브', 10900)],
      ),
    ],
  ),
  CatalogCategory(
    name: '미스트',
    group: '화장품',
    products: [
      CatalogProduct(
        id: 'ms_1',
        brand: '아벤느',
        name: '오 떼르말 스프레이 300ml',
        real: true,
        offers: [ShopOffer('올리브영', 22000), ShopOffer('쿠팡', 22000), ShopOffer('아이허브', 22000)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '수분 페이셜 미스트 100ml',
        offers: [ShopOffer('올리브영', 10600, originalPrice: 11700), ShopOffer('쿠팡', 10500), ShopOffer('아이허브', 10900)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '진정 미스트 150ml',
        offers: [ShopOffer('올리브영', 16900, originalPrice: 18700), ShopOffer('쿠팡', 15000), ShopOffer('아이허브', 14700)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '히알루론 미스트 120ml',
        offers: [ShopOffer('올리브영', 9400, originalPrice: 10800), ShopOffer('쿠팡', 10400), ShopOffer('아이허브', 11100)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '장미 미스트 100ml',
        offers: [ShopOffer('올리브영', 17900), ShopOffer('아이허브', 17000)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '시카 미스트 150ml',
        offers: [ShopOffer('올리브영', 8200), ShopOffer('쿠팡', 8600), ShopOffer('아이허브', 8900, originalPrice: 9900)],
      ),
      CatalogProduct(
        brand: '벨루아',
        name: '토닝 미스트 100ml',
        offers: [ShopOffer('올리브영', 10100, originalPrice: 11000), ShopOffer('쿠팡', 9200)],
      ),
      CatalogProduct(
        brand: '노바리프',
        name: '비타민 미스트 80ml',
        offers: [ShopOffer('쿠팡', 15800), ShopOffer('아이허브', 17200)],
      ),
      CatalogProduct(
        brand: '소라넬',
        name: '쿨링 미스트 200ml',
        offers: [ShopOffer('올리브영', 8600, originalPrice: 9300), ShopOffer('쿠팡', 8700), ShopOffer('아이허브', 9600)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '선 미스트 SPF50 100ml',
        offers: [ShopOffer('쿠팡', 8800, originalPrice: 9800)],
      ),
      CatalogProduct(
        brand: '루미넬',
        name: '미네랄 미스트 300ml',
        offers: [ShopOffer('올리브영', 12300), ShopOffer('쿠팡', 11500)],
      ),
      CatalogProduct(
        brand: '포레스타',
        name: '세럼 미스트 60ml',
        offers: [ShopOffer('올리브영', 14600), ShopOffer('쿠팡', 14400)],
      ),
      CatalogProduct(
        brand: '아델핀',
        name: '메이크업 픽서 미스트 100ml',
        offers: [ShopOffer('아이허브', 14100)],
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
                  '올리브영 · 쿠팡 · 아이허브 가격을 한눈에\n예시 제품 $totalProducts개',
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
          trailing: '예시 가격 기준',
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
              if (product.real)
                const Text(
                  '참고가',
                  style: TextStyle(color: mutedTextColor, fontSize: 11),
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

/// Example price history for each site, ending at today's example price.
///
/// The earlier weeks are made up from the product name so that the same
/// product always shows the same line.
Map<String, List<int>> sampleHistory(CatalogProduct product, {int weeks = 8}) {
  final seed = product.name.codeUnits.fold<int>(0, (sum, unit) => sum + unit);
  final result = <String, List<int>>{};
  for (var s = 0; s < product.offers.length; s++) {
    final offer = product.offers[s];
    final points = <int>[];
    for (var i = 0; i < weeks - 1; i++) {
      final wave = math.sin(seed * 0.7 + s * 1.9 + i * 0.9);
      final price = offer.price * (1 + 0.07 * wave);
      points.add((price / 100).round() * 100);
    }
    points.add(offer.price);
    result[offer.site] = points;
  }
  return result;
}

/// Line chart with one colored line per site.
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
            child: Text(
              formatWon(offer.price),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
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
          if (product.real)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: cardDecoration(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '참고 가격',
                    style: TextStyle(color: mutedTextColor, fontSize: 12),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '약 ${formatWon(product.lowestOffer.price)}',
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    '실제로 판매되는 제품이에요. 가격은 사이트와 시기에 따라 달라서 대략적인 참고용이에요. 아래에서 사이트별 실제 가격을 확인하세요',
                    style: TextStyle(color: mutedTextColor, fontSize: 12),
                  ),
                  for (final offer in product.offers)
                    if (offer.url != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            key: Key('direct_${offer.site}'),
                            onPressed: () => unawaited(_openOffer(context, offer)),
                            icon: const Icon(Icons.open_in_new, size: 18),
                            label: Text('${offer.site}에서 이 제품 보기'),
                          ),
                        ),
                      ),
                ],
              ),
            )
          else ...[
          const Text(
              '사이트별 가격 (예시)',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 2),
            const Text(
              '사이트를 누르면 해당 사이트로 이동해요',
              style: TextStyle(color: mutedTextColor, fontSize: 12),
            ),
            const SizedBox(height: 8),
            for (final offer in product.offers)
              _buildOfferRow(context, offer, identical(offer, lowest)),
            const SizedBox(height: 8),
            const Text(
              '가격 변화 (예시)',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: cardDecoration(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PriceChart(series: sampleHistory(product)),
                  const SizedBox(height: 8),
                  const Text(
                    '최근 8주의 예시 가격 변화예요',
                    style: TextStyle(color: mutedTextColor, fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final offer in product.offers)
                        SiteBadge(site: offer.site, compact: true),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
  ],
          const SizedBox(height: 12),
          ShopSearchCard(query: product.displayName, urlLauncher: urlLauncher),
          const Text(
            '표시된 브랜드와 가격은 예시입니다. 실제 가격은 사이트에서 확인하고, 구매한 뒤에는 내 프로필에서 기록하세요',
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
            '예시 가격을 채워 두었어요. 실제로 산 가격으로 고쳐 주세요.',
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
