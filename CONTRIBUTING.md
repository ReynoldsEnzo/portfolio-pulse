# Contributing to Portfolio Pulse

Contributions, bug reports, translations, and financial/security audits are very welcome!

## Local Setup

```bash
flutter pub get
flutter gen-l10n
flutter analyze
flutter test
```

## Guidelines

1. **Zero analyzer issues**: `flutter analyze` must report 0 errors, warnings, or lint infos.
2. **Test financial & codec changes**: Any modification to `domain/engine/` or `domain/parser/` must include unit tests covering edge cases and Portfolio Performance Desktop compatibility.
3. **100% Open-Source dependencies**: Only MIT / BSD / Apache-2.0 / MPL-2.0 compatible dependencies are accepted (no proprietary SDKs).
4. **Atomic commits**: Prefer small, focused commits with clear messages (`feat(...)`, `fix(...)`, `test(...)`).
5. **Never commit secrets or real `.portfolio` data**: Keep `android/key.properties`, `*.jks`, and personal financial files out of Git.
