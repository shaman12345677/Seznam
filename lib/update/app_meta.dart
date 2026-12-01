/// App identity and legal notice.
class AppMeta {
  static const name = 'Seznam';
  static const author = 'Tomáš Samek';
  static const copyrightYear = 2026;
  static const copyright = '© $copyrightYear $author. Všechna práva vyhrazena.';

  /// Public GitHub repo `owner/name` for Releases auto-update.
  /// Override at build: `--dart-define=SEZNAM_GITHUB_REPO=owner/seznam`
  /// or in Nastavení. Empty = update check skipped.
  static const githubRepo = String.fromEnvironment(
    'SEZNAM_GITHUB_REPO',
    defaultValue: 'shaman12345677/Seznam',
  );

  static const githubRepoPrefsKey = 'github_repo';
  static const autoUpdatePrefsKey = 'auto_update_enabled';
}
