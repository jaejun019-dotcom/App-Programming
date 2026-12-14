# 2023134038 정재준

앱프로그래밍기초 기말 프로젝트 **CareLens** 저장소입니다.
CareLens는 화장품·영양제를 1~3개월마다 사는 20~30대가 **산 가격을 기록하고, 가장 싼 판매처와 비교해 바로 그 쇼핑몰로 이동**하는 Flutter 앱입니다.

## 시연 영상 (34초)

![CareLens 시연](carelens/demo/carelens-demo.gif)

소리·고화질 원본: [carelens-demo.mp4](carelens/demo/carelens-demo.mp4)

## 어디에 무엇이 있나요

| 보고 싶은 것 | 위치 |
|---|---|
| 발표 장표 5장 + 장별 대본 | [carelens/presentation](carelens/presentation/README.md) |
| 발표 대본 원본 (시간 배분 포함) | [carelens/PRESENTATION.md](carelens/PRESENTATION.md) |
| 구현 기록 (기능 · 개발 과정 · 목표 달성 · AI 작업 방식 · 한계) | [carelens/IMPLEMENTATION.md](carelens/IMPLEMENTATION.md) |
| 앱 코드 | [carelens/lib/main.dart](carelens/lib/main.dart) |
| 자동 테스트 (19개) | [carelens/test/widget_test.dart](carelens/test/widget_test.dart) |
| AI 작업 규칙 (AGENTS.md) | [carelens/AGENTS.md](carelens/AGENTS.md) |
| 요구사항 문서 (PRD) | [과제/13주차/PRD (1).md](<과제/13주차/PRD (1).md>) |
| 기능 검사 스킬 (check-my-feature) | [과제/13주차/.agents/skills/check-my-feature/SKILL.md](과제/13주차/.agents/skills/check-my-feature/SKILL.md) |
| 13주차 과제 | [과제/13주차/13주차_과제.md](과제/13주차/13주차_과제.md) |
| 자동 검사 설정 (push마다 analyze + test) | [.github/workflows/flutter-test.yml](.github/workflows/flutter-test.yml) |

## 폴더 구조

```text
.
├── README.md                  ← 지금 보는 안내
├── .github/workflows/         ← 자동 검사 (flutter analyze, flutter test)
├── carelens/                  ← 기말 프로젝트 앱
│   ├── lib/main.dart          ← 앱 코드
│   ├── test/widget_test.dart  ← 자동 테스트 19개
│   ├── demo/                  ← 시연 영상 (mp4, gif)
│   ├── presentation/          ← 발표 장표 이미지 + 장별 대본
│   ├── PRESENTATION.md        ← 발표 대본
│   ├── IMPLEMENTATION.md      ← 구현 기록
│   └── AGENTS.md              ← AI 작업 규칙
└── 과제/13주차/               ← PRD, check-my-feature 스킬, 13주차 과제
```

## 직접 실행해 보기

```bash
cd carelens
flutter pub get
flutter run -d chrome
```

테스트: `flutter test`

## 잔디 심기 (과제)
- [잔디 심기 저장소 - 백준 문제 풀이 (jun)](https://github.com/jaejun019-dotcom/jun)
