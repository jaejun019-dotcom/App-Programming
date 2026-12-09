import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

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
  const ShopOffer(this.site, this.price, {this.originalPrice});

  final String site;
  final int price;

  /// Price before a discount, shown struck through when present.
  final int? originalPrice;
}

/// An example product sold on one or more shopping sites.
class CatalogProduct {
  const CatalogProduct({
    required this.brand,
    required this.name,
    required this.offers,
    this.imageUrl,
  });

  final String brand;
  final String name;
  final List<ShopOffer> offers;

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
    ],
  ),
  CatalogCategory(
    name: '마그네슘',
    group: '영양제',
    products: [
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
    ],
  ),
  CatalogCategory(
    name: '유산균',
    group: '영양제',
    products: [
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
    ],
  ),
  CatalogCategory(
    name: '비타민D',
    group: '영양제',
    products: [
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
    ],
  ),
  CatalogCategory(
    name: '멀티비타민',
    group: '영양제',
    products: [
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
    ],
  ),
  CatalogCategory(
    name: '토너',
    group: '화장품',
    products: [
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
    ],
  ),
  CatalogCategory(
    name: '에센스',
    group: '화장품',
    products: [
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
    ],
  ),
  CatalogCategory(
    name: '크림',
    group: '화장품',
    products: [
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
    ],
  ),
  CatalogCategory(
    name: '선크림',
    group: '화장품',
    products: [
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
    ],
  ),
];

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
  String _group = catalogGroups.first;

  Widget _buildCategoryCard(CatalogCategory category) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => CategoryPage(
                category: category,
                urlLauncher: widget.urlLauncher,
              ),
            ),
          ),
          child: Ink(
            padding: const EdgeInsets.all(16),
            decoration: cardDecoration(),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        category.name,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '제품 ${category.products.length}개',
                        style: const TextStyle(
                          color: mutedTextColor,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: mutedTextColor),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final categories = [
      for (final category in catalogCategories)
        if (category.group == _group) category,
    ];
    return Scaffold(
      appBar: AppBar(
        backgroundColor: tealColor,
        foregroundColor: Colors.white,
        title: const Row(
          children: [
            Icon(Icons.grid_view_rounded),
            SizedBox(width: 8),
            Text('CareLens'),
          ],
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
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
            const SizedBox(height: 12),
            Expanded(
              child: ListView(
                children: [
                  for (final category in categories)
                    _buildCategoryCard(category),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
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

/// Square product photo, or a drawn placeholder when there is no photo.
class CatalogPhoto extends StatelessWidget {
  const CatalogPhoto({super.key, required this.product, required this.group});

  final CatalogProduct product;
  final String group;

  Widget _buildPlaceholder() {
    final isSupplement = group == '영양제';
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isSupplement
              ? const [Color(0xFFDDF1EE), Color(0xFFB9E3DC)]
              : const [Color(0xFFFBE3DF), Color(0xFFF6C9C1)],
        ),
      ),
      child: Center(
        child: Icon(
          isSupplement ? Icons.medication_outlined : Icons.spa_outlined,
          size: 40,
          color: isSupplement ? tealColor : redColor,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final url = product.imageUrl;
    return AspectRatio(
      aspectRatio: 1,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: url == null
            ? _buildPlaceholder()
            : Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _buildPlaceholder(),
              ),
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
  });

  final CatalogProduct product;
  final String group;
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
              CatalogPhoto(product: product, group: group),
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
                formatWon(lowest.price),
                style: const TextStyle(
                  color: redColor,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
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
        backgroundColor: tealColor,
        foregroundColor: Colors.white,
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
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => CatalogItemPage(
                  product: product,
                  category: category,
                  urlLauncher: urlLauncher,
                ),
              ),
            ),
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

  Widget _buildOfferRow(ShopOffer offer, bool isLowest) {
    return Container(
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
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final lowest = product.lowestOffer;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: greenColor,
        foregroundColor: Colors.white,
        title: Text(category.name),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 240),
              child: CatalogPhoto(product: product, group: category.group),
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
          const Text(
            '사이트별 가격 (예시)',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          for (final offer in product.offers)
            _buildOfferRow(offer, identical(offer, lowest)),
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
          ShopSearchCard(query: product.name, urlLauncher: urlLauncher),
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
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: tealColor),
        scaffoldBackgroundColor: backgroundColor,
        useMaterial3: true,
      ),
      builder: (context, child) => PhoneFrame(child: child ?? const SizedBox()),
      home: HomeShell(urlLauncher: urlLauncher),
    );
  }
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
      color: const Color(0xFFE3E7EA),
      child: Center(
        child: Container(
          width: phoneWidth,
          margin: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: const Color(0xFF263238), width: 6),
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
    final isSupplement = product.category == '영양제';
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isSupplement ? const Color(0xFFDDF1EE) : const Color(0xFFFBE3DF),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        String.fromCharCode(product.name.runes.first),
        style: TextStyle(
          color: isSupplement ? tealColor : redColor,
          fontSize: size * 0.4,
          fontWeight: FontWeight.bold,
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: tealColor,
        foregroundColor: Colors.white,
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
      content: SingleChildScrollView(
        child: Column(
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
