# Seznam

Šifrovaná databáze počítačů a uživatelů pro macOS, Windows a iOS.

**Copyright © 2026 Tomáš Samek.** Všechna práva vyhrazena.

## Funkce

- Vault soubor `seznam.vault` šifrovaný hlavním heslem (Argon2id + AES-256-GCM)
- Uložení ve složce OneDrive / Google Drive (cloud synchronizuje soubor sám)
- Vyhledávání počítačů a uživatelů
- Detail s IP, MAC, umístěním, hesly, čipy a licencemi
- Import z Excel/TXT/CSV
- Export dat (Excel / CSV ZIP) a záloha vaultu
- Ruční přidání / úprava / smazání
- Autoaktualizace z GitHub Releases (macOS, Windows)
- Biometrické odemčení: Face ID / Touch ID (iOS, macOS), Windows Hello

## Sync (OneDrive)

- **Mac/Windows:** vault musí ležet ve složce OneDrive / Google Drive — cloud syncuje soubor sám.
- **iOS:** úložiště appky OneDrive **nesyncuje**. Vault vyberte ve **Files → OneDrive** (stejný `seznam.vault` jako na Macu). Volba „Jen v telefonu“ = bez sync.

## Spuštění (Mac)

```bash
flutter pub get
flutter run -d macos
```

## Instalace na iPhone (Xcode)

Bundle ID: `cz.samekt.seznam` · Team: `5VL45NGMHA`

1. Připoj iPhone (kabel nebo wireless) a odemkni ho.
2. Připrav Flutter konfiguraci:

```bash
flutter pub get
flutter build ios --config-only --flavor Seznam
open ios/Seznam.xcworkspace
```

3. V Xcode: schéma/target **Seznam** (Release) → Signing & Capabilities → Team Samek, Bundle ID `cz.samekt.seznam`.
4. Destination = tvůj iPhone → **Product → Run** (Release, ne Debug — Debug z plochy po vypnutí neběží).
5. Na iPhonu jednou: Nastavení → Obecné → VPN a správa zařízení → důvěřovat vývojáři.

Pozn.: Flutter CLI na iOS potřebuje `--flavor Seznam` (schéma už není `Runner`). Symlinky `ios/Runner` → `Seznam` jsou jen kvůli Flutter tooling.

## První spuštění

1. **Vytvořit nový vault** → vyberte složku v OneDrive nebo Google Drive
2. Zvolte silné hlavní heslo (min. 8 znaků)
3. **Import** → načtěte např.:
   - `kody cipu.txt`
   - `kody skolka-Admin-Pc.xlsx`
   - `číslovací_plán.xlsx`
   - volitelně `mac.txt`, `Office - Pc.xlsx`

## Aktualizace (GitHub Releases)

Repo musí být **veřejné**. Appka volá `GET /repos/{owner}/{name}/releases/latest`.

### Nastavení v appce

- **Nastavení → Aktualizace → GitHub repo** = `owner/seznam`
- nebo build: `--dart-define=SEZNAM_GITHUB_REPO=owner/seznam`
- Automatická kontrola po odemčení (max. 1× / 24 h), vypínatelné přepínačem

### Vydání nové verze

1. Zvedni `version:` v `pubspec.yaml` (např. `1.0.1+2`)
2. Commit + tag `v1.0.1` a push tagu
3. CI nahraje **Windows**:
   - `Seznam-1.0.1-win-x64-setup.exe`
   - `Seznam-1.0.1-win-x64.zip`
4. **macOS** (lokálně, Developer ID + Podpis API klíč):

```bash
# volitelně: cp tool/.env.notarize.example tool/.env.notarize
./tool/notarize_macos.sh --upload
```

   Výstup v `/tmp/seznam-dist/`: notarizovaný `*-macos.dmg` + `*-macos.zip` → `gh release upload`.

5. Na macOS/Windows appka nabídne **Aktualizovat teď** (ZIP → skript → restart)
6. iOS otevře stránku release (bez tiché instalace)

Výchozí repo v appce: `shaman12345677/Seznam`.

Pro **povinnou** aktualizaci dejte do body release text `[mandatory]`.

### macOS notarizace (ověření)

Credentials: složka `Podpis` (`AuthKey_248C9LR3S4.p8`, Team `5VL45NGMHA`). Certifikát v Keychainu: Developer ID Application.

```bash
xcrun stapler validate /tmp/seznam-dist/Seznam.app
spctl --assess --verbose=4 --type execute /tmp/seznam-dist/Seznam.app
# očekávej: accepted / Notarized Developer ID
```

## Ikona

Zdroj: `assets/icon/seznam.png` (1024×1024). Generování:

```bash
dart run flutter_launcher_icons
```

## Bezpečnost

- Hesla a klíče jsou uvnitř šifrovaného vaultu
- Nastavitelný auto-zámek po nečinnosti
- Master heslo se nikde neukládá v plain textu
