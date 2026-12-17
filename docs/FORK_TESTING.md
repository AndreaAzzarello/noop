# Fork test baseline

How to run the test suites on a non-English Mac and get a clean, explained baseline. Fork-only file.
No scheme or `project.yml` change: forcing the language there would add the `AppLanguageTests` failure below to CI.

## Commands

StrandTests (macOS), language forced to English:

```bash
xcodebuild test -project Strand.xcodeproj -scheme Strand -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO -testLanguage en
```

StrandDesign (`swift test` has no language option, so go through xcodebuild):

```bash
cd Packages/StrandDesign && xcodebuild test -scheme StrandDesign -destination 'platform=macOS' -testLanguage en
```

Python Tools (resolve the temp dir: macOS reports `/var/...` while tests compare `/private/var/...`):

```bash
TMPDIR=$(python3 -c 'import os,tempfile;print(os.path.realpath(tempfile.gettempdir()))') \
  python3 -m unittest discover -s Tools -p 'test_*.py'
```

## Baseline (Mac in Italian locale)

| Suite | Without the method | With the method |
|---|---|---|
| StrandTests | 60 tests (94 assertions) | 2 tests (3 assertions) |
| StrandDesign | 1 | 0 |
| Python Tools | 7 | 2 |

`-testRegion US` alone changes nothing; the language is what matters.

## Expected residuals

- `AppLanguageTests.testExplicitLanguageWritesAndSystemRemovesAppleOverride`: created by the forcing itself.
  `-testLanguage` puts `-AppleLanguages` in the argument domain, which outranks the test's own suite.
  It passes without the option.
- `DetectedWorkoutReconciliationTests.testOptInCandidatePublishesTwelveMinutesAndOnlyLogsTenFifteenMinuteShadows`:
  the upstream test has no motion data, and the fork-only G20 gate (`AutoWorkoutMotionGate`, `requireMotion`
  on by default) rejects the candidate as `motionMissing`. Open question: obsolete test or product behaviour.
- `tests.test_parity_governance_acceptance` (2 tests): the derived twin map drifted from fork source
  (`fingerprintsCanBeSkipped` has no Kotlin twin). Fixing it needs `parity_ledger --refresh-derived`, which
  rewrites checked-in upstream files, so it is left as is.
- `python3 Tools/i18n_audit.py --ci fork-main` exits 0. Against `upstream/main` it still exits 1 (33 new
  literals, down from 367): fork screens and widgets whose copy is absent from every catalogue, among them
  `ForkEnergyReportCard.swift`, which is missing from `Fork.xcstrings`. Real gaps, left as they are.
  `Fork.xcstrings` is checked for existence only; it carries en + it, so focus-locale gaps are not gated.
- `UnescalatedWorkTests.testAwaitingADetachedTaskEscalatesItInstead` is known flaky; it passed in every run
  made for this baseline.
