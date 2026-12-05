# JC-BEST Schools Teacher Appraisal Automation App

A Flutter & Dart mobile application designed with a dark cosmic **glassmorphism** UI to automate teacher appraisals across **JC-BEST Schools, International**.

## Supported School Programs

1. **Nursery / Primary (Weekday)** — Weighted (`meanRaw × UnitWeight × 4 / 113`)
2. **Secondary (Weekday)** — Weighted (`meanRaw × UnitWeight × 4 / 115`)
3. **Night School** — Direct per-parameter evaluator average (`meanRaw`)
4. **Saturday School** — Direct per-parameter evaluator average (`meanRaw`)

## 10 Assessment Parameters (49 Sub-parameters)

Each sub-parameter is scored on a `0.0 – 4.0` scale (`<1.0` Poor, `1.0–1.9` Fair, `2.0–2.4` Average, `2.5–3.4` Very Good, `3.5–4.0` Excellent), with support for marking a teacher `ABSENT` (excluded from numeric averages just like Excel `AVERAGE`).

| # | Parameter | Unit Weight | Sub-items | Max Raw |
|---|-----------|-------------|-----------|---------|
| 1 | Appearance | 2 | 5 | 20.0 |
| 2 | Tutorial Time Management | 4 | 5 | 20.0 |
| 3 | Class Management & Discipline | 7 | 5 | 20.0 |
| 4 | Teaching Knowledge & Job Communication | 7 | 5 | 20.0 |
| 5 | Critical Thinking | 4 | 5 | 20.0 |
| 6 | Knowledge of Teaching Topic | 7 | 5 | 20.0 |
| 7 | Focus on Pupil/Student's Satisfaction | 5 | 5 | 20.0 |
| 8 | Value Addition / Innovation | 4 | 4 | 16.0 |
| 9 | Flexible Grouping | 4 | 5 | 20.0 |
| 10 | Output Quality of Work / Note Checking | 6 | 5 | 20.0 |

## Next Phase Ready: Allocations & Auth

- `TeacherProfile.code` and `DirectorateOfficer` identity switching are built into the data model so `FINAL GENERAL ALLOCATIONS 1ST TERM 2627.xlsx` can be mapped directly to authenticated Directorate Officers in Phase 2.

## Verification

Run the standalone Excel formula parity & scoring verification suite using Dart:

```bash
dart run tool/verify_scoring.dart
```

Run the Flutter app (once Flutter Material Fonts / SDK assets are cached):

```bash
flutter pub get
flutter run
```
