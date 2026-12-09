import 'dart:convert';

import 'package:carelens/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void useTallScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> openProfile(WidgetTester tester) async {
  await tester.tap(
    find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('내 프로필'),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });
  testWidgets('사례 1: 이름과 종류를 입력해 추가하면 목록에 한 번 표시된다', (tester) async {
    useTallScreen(tester);
    // Arrange: 제품이 0개인 상태로 앱을 연다.
    await tester.pumpWidget(const CareLensApp());
    await openProfile(tester);
    expect(find.text('제품을 추가해 주세요'), findsOneWidget);

    // Act: 제품 추가 창에서 이름을 입력하고 추가를 누른다. 종류는 등록된 제품에서 정해진다.
    await tester.tap(find.byKey(const Key('openAddButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('nameField')), '오메가3 60캡슐');
    await tester.pump();
    await tester.tap(find.byKey(const Key('addButton')));
    await tester.pumpAndSettle();

    // Assert: 목록에 한 건만 보이고 종류는 영양제이며 빈 목록 안내는 사라진다.
    expect(find.text('오메가3 60캡슐'), findsOneWidget);
    expect(find.text('영양제'), findsOneWidget);
    expect(find.text('제품을 추가해 주세요'), findsNothing);
  });

  testWidgets('사례 2: 이름을 비운 채 추가하면 안내가 보이고 제품은 추가되지 않는다', (tester) async {
    // Arrange: 제품이 0개인 상태로 앱을 연다.
    await tester.pumpWidget(const CareLensApp());
    await openProfile(tester);

    // Act: 제품 추가 창에서 이름을 비운 채 추가를 누른다.
    await tester.tap(find.byKey(const Key('openAddButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('addButton')));
    await tester.pump();

    // Assert: 안내가 보이고 목록은 비어 있다.
    expect(find.text('제품 이름을 입력해 주세요'), findsOneWidget);
    expect(find.text('제품을 추가해 주세요'), findsOneWidget);
  });

  test('최저가는 기록 중 가장 낮은 가격이다', () {
    final product = Product(name: '오메가3 60캡슐', category: '영양제');
    product.records.addAll([
      PriceRecord(shop: '쇼핑몰 A', price: 26900, date: DateTime(2026, 11, 10)),
      PriceRecord(shop: '쇼핑몰 B', price: 24900, date: DateTime(2026, 11, 16)),
      PriceRecord(shop: '쇼핑몰 C', price: 27500, date: DateTime(2026, 11, 12)),
    ]);

    expect(product.lowest?.shop, '쇼핑몰 B');
    expect(product.lowest?.price, 24900);
  });

  test('제품과 가격 기록을 JSON으로 직렬화하고 복원할 수 있다', () {
    final product = Product(name: '수분크림 50ml', category: '화장품');
    product.records.addAll([
      PriceRecord(shop: '쇼핑몰 A', price: 18900, date: DateTime(2026, 12, 1)),
      PriceRecord(shop: '쇼핑몰 B', price: 15900, date: DateTime(2026, 12, 2)),
    ]);

    final encoded = jsonEncode(product.toJson());
    final restored = Product.fromJson(
      jsonDecode(encoded) as Map<String, Object?>,
    );

    expect(restored.name, '수분크림 50ml');
    expect(restored.category, '화장품');
    expect(restored.records, hasLength(2));
    expect(restored.lowest?.shop, '쇼핑몰 B');
    expect(restored.lowest?.price, 15900);
    expect(restored.records.first.date, DateTime(2026, 12, 1));
  });

  testWidgets('홈 목록 카드에 기록이 없으면 가격 기록 없음이 표시된다', (tester) async {
    await tester.pumpWidget(const CareLensApp());
    await openProfile(tester);
    await tester.tap(find.byKey(const Key('openAddButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('nameField')), '수분크림 50ml');
    await tester.tap(find.byKey(const Key('addButton')));
    await tester.pumpAndSettle();

    expect(find.text('수분크림 50ml'), findsOneWidget);
    expect(find.text('가격 기록 없음'), findsOneWidget);
  });

  testWidgets('홈 목록 카드에 최저가와 판매처가 함께 표시된다', (tester) async {
    useTallScreen(tester);
    await tester.pumpWidget(const CareLensApp());
    await openProfile(tester);

    await tester.tap(find.byKey(const Key('openAddButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('nameField')), '수분크림 50ml');
    await tester.tap(find.byKey(const Key('addButton')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('수분크림 50ml'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('recordButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('shopField')), '쇼핑몰 B');
    await tester.enterText(find.byKey(const Key('priceField')), '18000');
    await tester.tap(find.byKey(const Key('saveButton')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('recordButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('shopField')), '쇼핑몰 A');
    await tester.enterText(find.byKey(const Key('priceField')), '15000');
    await tester.tap(find.byKey(const Key('saveButton')));
    await tester.pumpAndSettle();

    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.text('최저 15,000원 · 쇼핑몰 A'), findsOneWidget);
    expect(find.text('가격 기록 없음'), findsNothing);
  });

  test('주소가 없는 옛 JSON 기록과 주소가 있는 새 JSON 기록을 모두 복원한다', () {
    const legacyJson =
        '{"name":"비타민C","category":"영양제","records":[{"shop":"쇼핑몰 A","price":12000,"date":"2026-11-01T00:00:00.000"}]}';
    final legacyProduct = Product.fromJson(
      jsonDecode(legacyJson) as Map<String, Object?>,
    );
    expect(legacyProduct.records, hasLength(1));
    expect(legacyProduct.records.first.url, isNull);

    final withUrl = Product(
      name: '비타민C',
      category: '영양제',
      records: [
        PriceRecord(
          shop: '쇼핑몰 B',
          price: 11000,
          date: DateTime(2026, 12, 1),
          url: 'https://example.com/item/1',
        ),
      ],
    );
    final restoredWithUrl = Product.fromJson(
      jsonDecode(jsonEncode(withUrl.toJson())) as Map<String, Object?>,
    );
    expect(restoredWithUrl.records.first.url, 'https://example.com/item/1');
  });

  testWidgets('잘못된 상품 주소는 저장되지 않고 안내 메시지를 보여준다', (tester) async {
    useTallScreen(tester);
    await tester.pumpWidget(const CareLensApp());
    await openProfile(tester);

    await tester.tap(find.byKey(const Key('openAddButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('nameField')), '수분크림 50ml');
    await tester.tap(find.byKey(const Key('addButton')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('수분크림 50ml'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recordButton')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('shopField')), '쇼핑몰 A');
    await tester.enterText(find.byKey(const Key('priceField')), '15000');
    await tester.enterText(
      find.byKey(const Key('urlField')),
      'shop.example.com/item',
    );
    await tester.tap(find.byKey(const Key('saveButton')));
    await tester.pump();

    expect(find.text('상품 주소는 http:// 또는 https://로 시작해야 합니다'), findsOneWidget);
    expect(find.byKey(const Key('saveButton')), findsOneWidget);
  });

  testWidgets('주소를 입력해 기록하면 바로가기와 하단 바로 들어가기가 해당 주소를 연다', (tester) async {
    useTallScreen(tester);
    final launchedUris = <Uri>[];
    await tester.pumpWidget(
      CareLensApp(
        urlLauncher: (uri) async {
          launchedUris.add(uri);
          return true;
        },
      ),
    );
    await openProfile(tester);

    await tester.tap(find.byKey(const Key('openAddButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('nameField')), '수분크림 50ml');
    await tester.tap(find.byKey(const Key('addButton')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('수분크림 50ml'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recordButton')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('shopField')), '쇼핑몰 A');
    await tester.enterText(find.byKey(const Key('priceField')), '15000');
    await tester.enterText(
      find.byKey(const Key('urlField')),
      'https://shop.example.com/p/1',
    );
    await tester.tap(find.byKey(const Key('saveButton')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('바로가기'));
    await tester.pump();
    await tester.tap(find.text('쇼핑몰 A 바로 들어가기'));
    await tester.pump();

    expect(launchedUris, [
      Uri.parse('https://shop.example.com/p/1'),
      Uri.parse('https://shop.example.com/p/1'),
    ]);
  });

  testWidgets('주소를 비우고 기록하면 바로가기 시 기존 안내 메시지를 보여준다', (tester) async {
    useTallScreen(tester);
    final launchedUris = <Uri>[];
    await tester.pumpWidget(
      CareLensApp(
        urlLauncher: (uri) async {
          launchedUris.add(uri);
          return true;
        },
      ),
    );
    await openProfile(tester);

    await tester.tap(find.byKey(const Key('openAddButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('nameField')), '수분크림 50ml');
    await tester.tap(find.byKey(const Key('addButton')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('수분크림 50ml'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recordButton')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('shopField')), '쇼핑몰 A');
    await tester.enterText(find.byKey(const Key('priceField')), '15000');
    await tester.tap(find.byKey(const Key('saveButton')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('바로가기'));
    await tester.pump();

    expect(launchedUris, isEmpty);
    expect(find.text('쇼핑몰 A의 상품 주소가 없어요'), findsOneWidget);
  });

  testWidgets('링크 열기에 실패해도 앱이 죽지 않고 안내 메시지를 보여준다', (tester) async {
    useTallScreen(tester);
    await tester.pumpWidget(
      CareLensApp(urlLauncher: (_) async => throw Exception('launch failed')),
    );
    await openProfile(tester);

    await tester.tap(find.byKey(const Key('openAddButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('nameField')), '수분크림 50ml');
    await tester.tap(find.byKey(const Key('addButton')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('수분크림 50ml'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recordButton')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('shopField')), '쇼핑몰 A');
    await tester.enterText(find.byKey(const Key('priceField')), '15000');
    await tester.enterText(
      find.byKey(const Key('urlField')),
      'https://shop.example.com/fail',
    );
    await tester.tap(find.byKey(const Key('saveButton')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('바로가기'));
    await tester.pump();

    expect(find.text('쇼핑몰 A 상품 주소를 열 수 없습니다'), findsOneWidget);
  });

  test('제품 이미지 주소는 JSON으로 저장되고 옛 데이터는 이미지 없이 복원된다', () {
    final withImage = Product(
      name: '비타민D',
      category: '영양제',
      imageUrl: 'https://example.com/vitd.png',
    );
    final restored = Product.fromJson(
      jsonDecode(jsonEncode(withImage.toJson())) as Map<String, Object?>,
    );
    expect(restored.imageUrl, 'https://example.com/vitd.png');

    const legacyJson = '{"name":"비타민C","category":"영양제","records":[]}';
    final legacy = Product.fromJson(
      jsonDecode(legacyJson) as Map<String, Object?>,
    );
    expect(legacy.imageUrl, isNull);
  });


  testWidgets('판매처 검색 버튼은 제품 이름으로 각 사이트 검색 주소를 연다', (tester) async {
    useTallScreen(tester);
    final launchedUris = <Uri>[];
    await tester.pumpWidget(
      CareLensApp(
        urlLauncher: (uri) async {
          launchedUris.add(uri);
          return true;
        },
      ),
    );
    await openProfile(tester);

    await tester.tap(find.byKey(const Key('openAddButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('nameField')), '오메가3');
    await tester.tap(find.byKey(const Key('addButton')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('오메가3'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('search_올리브영')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('search_쿠팡')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('search_아이허브')));
    await tester.pump();

    expect(launchedUris.map((uri) => uri.host), [
      'www.oliveyoung.co.kr',
      'www.coupang.com',
      'kr.iherb.com',
    ]);
    expect(
      launchedUris.map((uri) => uri.queryParameters.values.single).toSet(),
      {'오메가3'},
    );
  });

  testWidgets('홈에서 영양제와 화장품을 전환하면 카테고리가 바뀐다', (tester) async {
    useTallScreen(tester);
    await tester.pumpWidget(const CareLensApp());

    expect(find.text('오메가3'), findsOneWidget);
    expect(find.text('토너'), findsNothing);

    await tester.tap(find.text('화장품'));
    await tester.pumpAndSettle();

    expect(find.text('토너'), findsOneWidget);
    expect(find.text('선크림'), findsOneWidget);
    expect(find.text('오메가3'), findsNothing);
  });


  testWidgets('프로필에서 제품을 삭제하면 목록에서 사라진다', (tester) async {
    useTallScreen(tester);
    await tester.pumpWidget(const CareLensApp());
    await openProfile(tester);

    await tester.tap(find.byKey(const Key('openAddButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('nameField')), '비타민C');
    await tester.tap(find.byKey(const Key('addButton')));
    await tester.pumpAndSettle();
    expect(find.text('비타민C'), findsOneWidget);

    await tester.tap(find.byKey(const Key('delete_비타민C')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmDeleteButton')));
    await tester.pumpAndSettle();

    expect(find.text('비타민C'), findsNothing);
    expect(find.text('제품을 추가해 주세요'), findsOneWidget);
  });

  testWidgets('카테고리에는 제품 카드가 보이고 눌러서 사이트별 가격과 검색 버튼을 연다', (tester) async {
    useTallScreen(tester);
    final launchedUris = <Uri>[];
    final product = catalogCategories.first.products.firstWhere(
      (item) => !item.real,
    );
    await tester.pumpWidget(
      CareLensApp(
        urlLauncher: (uri) async {
          launchedUris.add(uri);
          return true;
        },
      ),
    );

    expect(find.textContaining('제품 '), findsWidgets);
    await tester.tap(find.text(catalogCategories.first.name));
    await tester.pumpAndSettle();

    expect(find.text(product.name), findsOneWidget);
    expect(find.text(formatWon(product.lowestOffer.price)), findsOneWidget);

    await tester.tap(find.text(product.name));
    await tester.pumpAndSettle();

    expect(find.text('사이트별 가격 (예시)'), findsOneWidget);
    expect(find.text('최저'), findsOneWidget);
    expect(find.text('가격 변화 (예시)'), findsOneWidget);
    expect(find.byType(PriceChart), findsOneWidget);

    await tester.tap(find.byKey(const Key('search_올리브영')));
    await tester.pump();

    expect(launchedUris.single.host, 'www.oliveyoung.co.kr');
    expect(launchedUris.single.queryParameters.values.single, product.name);
  });

  test('모든 카테고리에는 예시 제품이 12개씩 있고 각 제품은 판매처가 하나 이상이다', () {
    for (final category in catalogCategories) {
      expect(category.products, hasLength(greaterThanOrEqualTo(12)), reason: category.name);
      for (final product in category.products) {
        expect(product.offers, isNotEmpty, reason: product.name);
      }
    }
  });

  test('예시 가격 변화는 사이트마다 8개이고 마지막 값은 현재 예시 가격이다', () {
    for (final category in catalogCategories) {
      for (final product in category.products) {
        final history = sampleHistory(product);
        expect(history.keys, product.offers.map((offer) => offer.site));
        for (final offer in product.offers) {
          final line = history[offer.site]!;
          expect(line, hasLength(8), reason: product.name);
          expect(line.last, offer.price, reason: product.name);
        }
      }
    }
  });

  testWidgets('홈에서 제품을 검색하면 결과가 나오고 지우면 카테고리로 돌아간다', (tester) async {
    useTallScreen(tester);
    await tester.pumpWidget(const CareLensApp());
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('searchField')), '알지오일');
    await tester.pumpAndSettle();

    expect(find.text('검색 결과'), findsOneWidget);
    expect(find.text('식물성 알지오일 오메가3'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('searchField')), '없는제품이름');
    await tester.pumpAndSettle();
    expect(find.text('검색 결과가 없어요'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('searchField')), '');
    await tester.pumpAndSettle();
    expect(find.text('영양제 카테고리'), findsOneWidget);
  });

  test('할인 제품은 할인율이 큰 순서로 나온다', () {
    final deals = dealsOf('영양제');

    expect(deals, isNotEmpty);
    for (final deal in deals) {
      expect(discountOffer(deal.product), isNotNull);
    }
    final percents = [
      for (final deal in deals) discountPercent(discountOffer(deal.product)!),
    ];
    expect(percents, orderedEquals([...percents]..sort((a, b) => b.compareTo(a))));
  });

  testWidgets('최근 본 제품을 눌러 구매 가격을 기록하면 내 제품에 추가된다', (tester) async {
    useTallScreen(tester);
    await tester.pumpWidget(const CareLensApp());
    await tester.pumpAndSettle();

    await tester.tap(find.text('오메가3'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('rTG 오메가3 60캡슐'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await openProfile(tester);

    final recent = find.byKey(const Key('recent_rTG 오메가3 60캡슐'));
    expect(recent, findsOneWidget);
    await tester.tap(recent);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('purchasePriceField')), '21000');
    await tester.tap(find.byKey(const Key('purchaseSaveButton')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('delete_rTG 오메가3 60캡슐')), findsOneWidget);
    expect(find.textContaining('21,000원'), findsOneWidget);
  });

  testWidgets('추가 창에서 이름을 입력하면 등록된 제품이 나오고 사이트와 가격을 고를 수 있다', (tester) async {
    useTallScreen(tester);
    await tester.pumpWidget(const CareLensApp());
    await tester.pumpAndSettle();
    await openProfile(tester);

    await tester.tap(find.byKey(const Key('openAddButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('nameField')), '알지오일');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('suggest_식물성 알지오일 오메가3')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('addShop_올리브영')), findsOneWidget);
    expect(find.byKey(const Key('addShop_쿠팡')), findsOneWidget);
    await tester.tap(find.byKey(const Key('addShop_올리브영')));
    await tester.pumpAndSettle();
    final priceField = tester.widget<TextField>(
      find.byKey(const Key('addPriceField')),
    );
    expect(priceField.controller!.text, '20700');

    await tester.tap(find.byKey(const Key('addButton')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('delete_식물성 알지오일 오메가3')), findsOneWidget);
    expect(find.textContaining('최저 20,700원 · 올리브영'), findsOneWidget);
  });

  testWidgets('추가 창에는 종류를 고르는 칩이 없고 등록되지 않은 이름도 추가된다', (tester) async {
    useTallScreen(tester);
    await tester.pumpWidget(const CareLensApp());
    await tester.pumpAndSettle();
    await openProfile(tester);
    await tester.tap(find.byKey(const Key('openAddButton')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('nameField')), '내가만든 비타민 제품');
    await tester.pumpAndSettle();
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.text('등록된 제품이 없어요. 이름 그대로 추가할 수 있어요'), findsOneWidget);

    await tester.tap(find.byKey(const Key('addButton')));
    await tester.pumpAndSettle();
    expect(find.text('내가만든 비타민 제품'), findsOneWidget);
    expect(find.text('영양제'), findsOneWidget);
  });

  testWidgets('사이트 가격 줄을 누르면 해당 사이트의 검색 페이지가 열린다', (tester) async {
    useTallScreen(tester);
    final opened = <Uri>[];
    await tester.pumpWidget(
      CareLensApp(
        urlLauncher: (uri) async {
          opened.add(uri);
          return true;
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('오메가3'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('rTG 오메가3 60캡슐'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('offer_쿠팡')));
    await tester.pump();

    expect(opened, hasLength(1));
    expect(opened.single.host, 'www.coupang.com');
  });

  test('카탈로그에는 카테고리가 그룹마다 14개 이상 있다', () {
    for (final group in catalogGroups) {
      final count = catalogCategories.where((c) => c.group == group).length;
      expect(count, greaterThanOrEqualTo(14), reason: group);
    }
  });

  testWidgets('구매 기록 화면에서 사이트는 고르기만 하고 제품 보러가기를 눌러야 열린다', (tester) async {
    useTallScreen(tester);
    final opened = <Uri>[];
    await tester.pumpWidget(
      CareLensApp(
        urlLauncher: (uri) async {
          opened.add(uri);
          return true;
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('오메가3'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('rTG 오메가3 60캡슐'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await openProfile(tester);
    await tester.tap(find.byKey(const Key('recent_rTG 오메가3 60캡슐')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('purchaseUrlField')), findsNothing);
    await tester.tap(find.byKey(const Key('purchaseShop_쿠팡')));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);

    await tester.tap(find.byKey(const Key('purchaseOpenButton')));
    await tester.pumpAndSettle();

    expect(opened, hasLength(1));
    expect(opened.single.host, 'www.coupang.com');
  });

  testWidgets('내 제품의 바로가기는 주소가 없어도 그 사이트 검색 페이지를 연다', (tester) async {
    useTallScreen(tester);
    final opened = <Uri>[];
    SharedPreferences.setMockInitialValues(<String, Object>{
      'carelens_products_v1': jsonEncode([
        {
          'name': '수분크림 50ml',
          'category': '화장품',
          'records': [
            {'shop': '아이허브', 'price': 12900, 'date': '2026-12-09T00:00:00.000'},
          ],
        },
      ]),
    });
    await tester.pumpWidget(
      CareLensApp(
        urlLauncher: (uri) async {
          opened.add(uri);
          return true;
        },
      ),
    );
    await tester.pumpAndSettle();
    await openProfile(tester);
    await tester.tap(find.text('수분크림 50ml'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('바로가기'));
    await tester.pump();

    expect(opened, hasLength(1));
    expect(opened.single.host, 'kr.iherb.com');
  });

  testWidgets('실제 제품은 참고가와 제품 보기 버튼이 나오고 버튼이 상품 주소를 연다', (tester) async {
    useTallScreen(tester);
    final opened = <Uri>[];
    await tester.pumpWidget(
      CareLensApp(
        urlLauncher: (uri) async {
          opened.add(uri);
          return true;
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('화장품'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('토너'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1025 독도 토너 200ml'));
    await tester.pumpAndSettle();

    expect(find.text('참고 가격'), findsOneWidget);
    expect(find.text('사이트별 가격 (예시)'), findsNothing);
    await tester.tap(find.byKey(const Key('direct_올리브영')));
    await tester.pump();

    expect(opened.single.host, 'www.oliveyoung.co.kr');
    expect(opened.single.queryParameters['goodsNo'], 'A000000132162');
  });

  test('실제 제품은 사진 파일 이름이 겹치지 않는 id를 가진다', () {
    final ids = <String>[];
    for (final category in catalogCategories) {
      for (final product in category.products) {
        if (product.real) {
          expect(product.id, isNotNull, reason: product.name);
          ids.add(product.id!);
        }
      }
    }
    expect(ids, isNotEmpty);
    expect(ids.toSet(), hasLength(ids.length));
  });
}
