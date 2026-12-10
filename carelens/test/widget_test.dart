import 'package:carelens/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 대화상자가 잘리지 않도록 화면을 크게 만든다.
void useTallScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<(ProductStore, List<Uri>)> pumpApp(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  useTallScreen(tester);
  final store = ProductStore();
  final opened = <Uri>[];
  await tester.pumpWidget(
    CareLensApp(
      store: store,
      launcher: (uri) async {
        opened.add(uri);
        return true;
      },
    ),
  );
  return (store, opened);
}

Future<void> addProduct(WidgetTester tester, String name, String cat) async {
  await tester.tap(find.byKey(const Key('addProductButton')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('nameField')), name);
  await tester.tap(find.byKey(Key('category_$cat')));
  await tester.pump();
  await tester.tap(find.byKey(const Key('saveProduct')));
  await tester.pumpAndSettle();
}

Future<void> addPrice(WidgetTester tester, String shop, String price) async {
  await tester.tap(find.byKey(const Key('addPriceButton')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('shopChip_$shop')));
  await tester.pump();
  await tester.enterText(find.byKey(const Key('priceField')), price);
  await tester.tap(find.byKey(const Key('savePrice')));
  await tester.pumpAndSettle();
}

void main() {
  test('shopUrl: 판매처별 검색 주소', () {
    expect(
      shopUrl('쿠팡', '수딩 크림').toString(),
      'https://www.coupang.com/np/search?q=%EC%88%98%EB%94%A9%20%ED%81%AC%EB%A6%BC',
    );
    expect(shopUrl('올리브영', 'a').host, 'www.oliveyoung.co.kr');
    expect(shopUrl('네이버 쇼핑', 'a').host, 'search.shopping.naver.com');
    expect(
      shopUrl('iHerb', 'a').toString(),
      'https://kr.iherb.com/search?kw=a',
    );
    final custom = shopUrl('무신사', 'a');
    expect(custom.host, 'search.naver.com');
    expect(custom.queryParameters['query'], '무신사 a');
  });

  test('현재 가격: 최신 날짜 우선, 같은 날짜면 나중에 입력한 것', () {
    final p = Product(
      id: 1,
      name: 'x',
      category: '화장품',
      records: [
        const PriceRecord(shop: '쿠팡', price: 100, date: '2026-12-01'),
        const PriceRecord(shop: '쿠팡', price: 300, date: '2026-12-05'),
        const PriceRecord(shop: '쿠팡', price: 200, date: '2026-12-02'),
        const PriceRecord(shop: '올리브영', price: 500, date: '2026-12-05'),
        const PriceRecord(shop: '올리브영', price: 400, date: '2026-12-05'),
      ],
    );
    final cur = {for (final r in p.currentPrices()) r.shop: r.price};
    expect(cur['쿠팡'], 300);
    expect(cur['올리브영'], 400);
    expect(p.lowest()!.shop, '쿠팡');
    expect(Product(id: 2, name: 'y', category: '영양제').lowest(), isNull);
  });

  testWidgets('빈 목록 안내와 헤더 버튼', (tester) async {
    await pumpApp(tester);
    expect(find.text('제품을 추가해 주세요'), findsOneWidget);
    expect(find.text('+ 제품 추가'), findsOneWidget);
    expect(find.text('샘플 데이터 채우기'), findsOneWidget);
    expect(find.text('초기화'), findsOneWidget);
  });

  testWidgets('제품 추가: 빈 이름은 막고, 입력하면 목록에 표시', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('addProductButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('nameField')), '   ');
    await tester.tap(find.byKey(const Key('saveProduct')));
    await tester.pump();
    expect(find.text('제품 이름을 입력해 주세요.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('nameField')), '오메가3');
    await tester.tap(find.byKey(const Key('category_영양제')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('saveProduct')));
    await tester.pumpAndSettle();
    expect(find.text('오메가3'), findsOneWidget);
    expect(find.text('영양제'), findsOneWidget);
    expect(find.text('가격 미기록'), findsOneWidget);
    expect(find.text('제품을 추가해 주세요'), findsNothing);
  });

  testWidgets('가격 기록 검증, 최저가 표시, 바로가기', (tester) async {
    final (_, opened) = await pumpApp(tester);
    await addProduct(tester, '수딩 크림', '화장품');
    await tester.tap(find.text('수딩 크림'));
    await tester.pumpAndSettle();

    expect(find.text('아직 기록된 가격이 없어요'), findsOneWidget);
    final goLowest = find.byKey(const Key('goLowestButton'));
    expect(tester.widget<FilledButton>(goLowest).onPressed, isNull);

    // 검증: 빈 값, 0, 숫자가 아닌 값
    await tester.tap(find.byKey(const Key('addPriceButton')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('priceNotice')), findsOneWidget);
    for (final bad in ['', '0', 'abc']) {
      await tester.enterText(find.byKey(const Key('priceField')), bad);
      await tester.tap(find.byKey(const Key('savePrice')));
      await tester.pump();
      expect(find.text('가격은 0보다 큰 숫자로 입력해 주세요.'), findsOneWidget);
    }
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();

    await addPrice(tester, '쿠팡', '24,500');
    await addPrice(tester, '올리브영', '22900');

    // 내 기록(쿠팡 24,500 · 올리브영 22,900)과 기록하지 않은 판매처의 예시 가격을
    // 합친 목록에서 가장 싼 곳이 최저가가 된다.
    expect(find.text('최저가'), findsOneWidget);
    expect(find.text('22,900원'), findsWidgets);
    expect(find.byKey(const Key('exampleNotice')), findsOneWidget);

    await tester.tap(find.byKey(const Key('go_쿠팡')));
    expect(opened.last.host, 'www.coupang.com');

    final product = Product(
      id: 0,
      name: '수딩 크림',
      category: '화장품',
      records: const [
        PriceRecord(shop: '쿠팡', price: 24500, date: '2000-01-01'),
        PriceRecord(shop: '올리브영', price: 22900, date: '2000-01-01'),
      ],
    );
    final lowest = mergedPrices(product, const ExamplePriceSource()).first;
    await tester.tap(goLowest);
    expect(opened.last, shopUrl(lowest.shop, '수딩 크림'));

    // 목록으로 돌아오면 같은 최저가와 판매처가 카드에 보인다.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
      find.textContaining('최저 ${formatWon(lowest.price)}'),
      findsOneWidget,
    );
    expect(find.textContaining(lowest.shop), findsOneWidget);
  });

  testWidgets('직접 입력 판매처는 이름이 필요하고 네이버 검색으로 연결', (tester) async {
    final (_, opened) = await pumpApp(tester);
    await addProduct(tester, '비타민D', '영양제');
    await tester.tap(find.text('비타민D'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('addPriceButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shopChip_직접 입력')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('priceField')), '9900');
    await tester.tap(find.byKey(const Key('savePrice')));
    await tester.pump();
    expect(find.text('판매처 이름을 입력해 주세요.'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('customShopField')), '무신사');
    await tester.tap(find.byKey(const Key('savePrice')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('go_무신사')));
    expect(opened.last.host, 'search.naver.com');
    expect(opened.last.queryParameters['query'], '무신사 비타민D');
  });

  testWidgets('샘플 데이터 채우기 후 초기화', (tester) async {
    final (store, _) = await pumpApp(tester);
    await tester.tap(find.byKey(const Key('sampleButton')));
    await tester.pumpAndSettle();
    expect(store.products.length, 3);
    expect(find.text('닥터지 레드 블레미쉬 수딩 크림'), findsOneWidget);
    expect(find.textContaining('22,900원'), findsOneWidget);

    await tester.tap(find.byKey(const Key('resetButton')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmReset')));
    await tester.pumpAndSettle();
    expect(store.products, isEmpty);
    expect(find.text('제품을 추가해 주세요'), findsOneWidget);
  });

  testWidgets('가격 입력에 쉼표가 자동으로 들어간다', (tester) async {
    await pumpApp(tester);
    await addProduct(tester, '토너', '화장품');
    await tester.tap(find.text('토너'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('addPriceButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('priceField')), '1234567');
    await tester.pump();
    expect(find.text('1,234,567'), findsOneWidget);
  });

  testWidgets('가격 기록 삭제와 되돌리기', (tester) async {
    final (store, _) = await pumpApp(tester);
    await addProduct(tester, '진정 토너', '화장품');
    await tester.tap(find.text('진정 토너'));
    await tester.pumpAndSettle();
    await addPrice(tester, '쿠팡', '24500');
    await addPrice(tester, '올리브영', '22900');
    expect(find.byKey(const Key('shop_올리브영')), findsOneWidget);

    // 올리브영 기록(두 번째로 입력, 인덱스 1)을 지우면 쿠팡이 최저가가 된다.
    await tester.tap(find.byKey(const Key('deleteRecord_1')));
    await tester.pumpAndSettle();
    expect(store.products.single.records.length, 1);
    // 올리브영 줄은 내 기록 대신 예시 가격으로 바뀐다.
    expect(
      find.descendant(
        of: find.byKey(const Key('shop_올리브영')),
        matching: find.text('예시'),
      ),
      findsOneWidget,
    );
    expect(store.products.single.lowest()!.shop, '쿠팡');

    await tester.tap(find.text('되돌리기'));
    await tester.pumpAndSettle();
    expect(store.products.single.records.length, 2);
    expect(store.products.single.lowest()!.shop, '올리브영');
  });

  testWidgets('제품 삭제와 되돌리기', (tester) async {
    final (store, _) = await pumpApp(tester);
    await addProduct(tester, '선크림', '화장품');
    await tester.tap(find.text('선크림'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('deleteProductButton')));
    await tester.pumpAndSettle();
    expect(store.products, isEmpty);
    expect(find.text('제품을 추가해 주세요'), findsOneWidget);

    await tester.tap(find.text('되돌리기'));
    await tester.pumpAndSettle();
    expect(find.text('선크림'), findsOneWidget);
  });

  testWidgets('검색과 카테고리 필터', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('sampleButton')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('filter_영양제')));
    await tester.pumpAndSettle();
    expect(find.text('종근당건강 프로메가 오메가3'), findsOneWidget);
    expect(find.text('라운드랩 자작나무 선크림'), findsNothing);

    await tester.tap(find.byKey(const Key('filter_전체')));
    await tester.enterText(find.byKey(const Key('searchField')), '선크림');
    await tester.pumpAndSettle();
    expect(find.text('라운드랩 자작나무 선크림'), findsOneWidget);
    expect(find.text('종근당건강 프로메가 오메가3'), findsNothing);

    await tester.enterText(find.byKey(const Key('searchField')), '없는제품');
    await tester.pumpAndSettle();
    expect(find.text('조건에 맞는 제품이 없어요'), findsOneWidget);
  });

  testWidgets('쇼핑몰을 열지 못하면 안내한다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    useTallScreen(tester);
    final store = ProductStore();
    await tester.pumpWidget(
      CareLensApp(store: store, launcher: (_) async => false),
    );
    await addProduct(tester, '토너', '화장품');
    await tester.tap(find.text('토너'));
    await tester.pumpAndSettle();
    await addPrice(tester, 'iHerb', '15000');
    await tester.tap(find.byKey(const Key('goLowestButton')));
    await tester.pumpAndSettle();
    expect(find.textContaining('페이지를 열지 못했어요'), findsOneWidget);
  });

  test('예시 가격: 항상 같은 값, 기준가 ±12%, 100원 단위', () {
    final p = Product(
      id: 1,
      name: '진정 토너',
      category: '화장품',
      records: [
        const PriceRecord(shop: '쿠팡', price: 24500, date: '2026-12-01'),
      ],
    );
    const src = ExamplePriceSource();
    final a = src.pricesFor(p);
    final b = src.pricesFor(p);
    expect(a.map((m) => m.shop).toSet(), shopNames.toSet());
    expect(a.map((m) => m.price), b.map((m) => m.price));
    for (final m in a) {
      expect(m.price % 100, 0);
      expect(m.price, inInclusiveRange(21500, 27500));
    }
    expect(src.pricesFor(Product(id: 2, name: 'x', category: '화장품')), isEmpty);

    // 웹과 앱에서 같은 값이 나와야 한다 (2^53을 넘는 계산이 없어야 함).
    final fixed = {for (final m in a) m.shop: m.price};
    expect(fixed['네이버 쇼핑'], 27200);
  });

  test('구매 표시는 저장되고, 예전 데이터는 구매 아님으로 읽는다', () {
    const r = PriceRecord(
      shop: '쿠팡',
      price: 100,
      date: '2026-12-01',
      purchased: true,
    );
    expect(PriceRecord.fromJson(r.toJson()).purchased, isTrue);
    final old = PriceRecord.fromJson({
      'shop': '쿠팡',
      'price': 100,
      'date': '2026-12-01',
    });
    expect(old.purchased, isFalse);
  });

  testWidgets('맨 위에 내가 산 가격, 판매처별 가격은 내 기록과 예시를 합쳐 비교', (tester) async {
    final (store, opened) = await pumpApp(tester);
    await addProduct(tester, '진정 토너', '화장품');
    await tester.tap(find.text('진정 토너'));
    await tester.pumpAndSettle();
    expect(find.textContaining('"내가 산 가격이에요"를 체크하면'), findsOneWidget);

    await tester.tap(find.byKey(const Key('addPriceButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('priceField')), '24500');
    await tester.tap(find.byKey(const Key('purchasedCheck')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('savePrice')));
    await tester.pumpAndSettle();

    final p = store.products.single;
    expect(p.lastPurchase()!.price, 24500);
    final summary = find.byKey(const Key('purchaseSummary'));
    expect(
      find.descendant(of: summary, matching: find.text('내가 산 가격')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: summary, matching: find.text('24,500원')),
      findsOneWidget,
    );

    final merged = mergedPrices(p, const ExamplePriceSource());
    // 쿠팡은 내 기록, 나머지 판매처는 예시 가격.
    expect(merged.length, shopNames.length);
    expect(merged.where((m) => !m.isExample).single.shop, '쿠팡');
    expect(find.text('구매'), findsWidgets);

    final low = merged.first;
    final verdict = tester.widget<Text>(
      find.byKey(const Key('purchaseVerdict')),
    );
    expect(
      verdict.data,
      low.price < 24500
          ? contains('${formatWon(24500 - low.price)} 더 싸게 살 수 있어요')
          : '다른 판매처보다 싸게 샀어요',
    );
    for (final m in merged.where((m) => m.isExample)) {
      final d = m.price - 24500;
      final text = d < 0
          ? '${formatWon(-d)} 더 싸요'
          : d > 0
          ? '${formatWon(d)} 더 비싸요'
          : '산 가격과 같아요';
      expect(
        find.descendant(
          of: find.byKey(Key('shop_${m.shop}')),
          matching: find.text(text),
        ),
        findsOneWidget,
      );
    }
    await tester.tap(find.byKey(Key('go_${low.shop}')));
    expect(opened.last, shopUrl(low.shop, '진정 토너'));
  });

  test('연습 때 쓰던 예전 저장 데이터는 보이지 않고 지워진다', () async {
    SharedPreferences.setMockInitialValues({
      'carelens_mvp_v1': '{"products":[{"id":1,"name":"연습 제품","category":"화장품","records":[]}],"nextId":2}',
    });
    final store = ProductStore();
    await store.load();
    expect(store.products, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('carelens_mvp_v1'), isFalse);
  });

  testWidgets('발표 시연: 닥터지 수딩 크림, 쿠팡 27,900원(산 가격) 하나만 기록', (tester) async {
    final (_, opened) = await pumpApp(tester);
    await addProduct(tester, '닥터지 수딩 크림', '화장품');
    await tester.tap(find.text('닥터지 수딩 크림'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('addPriceButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('priceField')), '27900');
    await tester.tap(find.byKey(const Key('purchasedCheck')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('savePrice')));
    await tester.pumpAndSettle();

    // (1) 맨 위: 내가 산 가격과 더 싸게 살 수 있는 곳
    final verdict = tester.widget<Text>(
      find.byKey(const Key('purchaseVerdict')),
    );
    expect(verdict.data, '지금 올리브영에서 2,300원 더 싸게 살 수 있어요');
    // (2) 올리브영: 직접 확인한 판매가 25,600원, 최저가
    Finder inOliveYoung(String text) => find.descendant(
      of: find.byKey(const Key('shop_올리브영')),
      matching: find.text(text),
    );
    expect(inOliveYoung('최저가'), findsOneWidget);
    expect(inOliveYoung('판매가 확인'), findsOneWidget);
    expect(inOliveYoung('25,600원'), findsOneWidget);
    expect(inOliveYoung('예시'), findsNothing);
    // 나머지는 예시 가격
    for (final (shop, price) in [('네이버 쇼핑', '26,400원'), ('iHerb', '28,900원')]) {
      expect(
        find.descendant(
          of: find.byKey(Key('shop_$shop')),
          matching: find.text(price),
        ),
        findsOneWidget,
      );
    }
    // (3) 바로가기가 올리브영 상품 페이지를 연다
    await tester.tap(find.byKey(const Key('goLowestButton')));
    expect(opened.last.toString(), demoProductUrl);
  });

  test('시연 제품만 올리브영 상품 페이지로 연결된다', () {
    expect(shopUrl('올리브영', '닥터지 수딩크림').toString(), demoProductUrl);
    expect(shopUrl('쿠팡', '닥터지 수딩 크림').host, 'www.coupang.com');
    expect(shopUrl('올리브영', '진정 토너').path, '/store/search/getSearchMain.do');
  });

  test('저장한 데이터를 다시 불러온다', () async {
    SharedPreferences.setMockInitialValues({});
    final a = ProductStore();
    await a.addProduct('토너', '화장품');
    await a.addRecord(
      a.products.first.id,
      const PriceRecord(shop: 'iHerb', price: 15000, date: '2026-12-09'),
    );
    final b = ProductStore();
    await b.load();
    expect(b.products.single.name, '토너');
    expect(b.products.single.lowest()!.price, 15000);
  });
}
