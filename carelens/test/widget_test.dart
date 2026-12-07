import 'package:carelens/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('사례 1: 이름과 종류를 입력해 추가하면 목록에 한 번 표시된다', (tester) async {
    // Arrange: 제품이 0개인 상태로 앱을 연다.
    await tester.pumpWidget(const CareLensApp());
    expect(find.text('제품을 추가해 주세요'), findsOneWidget);

    // Act: 제품 추가 창에서 이름과 종류를 입력하고 추가를 누른다.
    await tester.tap(find.byKey(const Key('openAddButton')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('nameField')), '오메가3 60캡슐');
    await tester.tap(find.text('영양제'));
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
}