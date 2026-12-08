<div align="center">

<img src=".github/coatpad.png" alt="CoatPad" width="160">

# CoatPad

**A native macOS trackpad navigation and Procreate-style tap shortcut extension for 3DCoat and 3DCoatTextura. Smooth pinch-to-zoom, 2-finger pan/orbit, 3-finger navigation, 1-finger hover orbit, and 2/3-finger tap Undo and Redo.**

[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-000000?logo=apple)
![Universal arm64 + x86_64](https://img.shields.io/badge/Arch-arm64%20%2B%20x86__64-0071C5)
[![CI](https://github.com/infinition/CoatPad/actions/workflows/ci.yml/badge.svg)](https://github.com/infinition/CoatPad/actions/workflows/ci.yml)
[![Release](https://github.com/infinition/CoatPad/releases/latest)](https://github.com/infinition/CoatPad/releases)

[English](#english) | [Français](#francais)

</div>

---

<a name="english"></a>

## English

3DCoat's default viewport navigation expects a 3-button mouse with a physical middle click, leaving MacBook and Magic Trackpad users without native pinch-to-zoom, smooth 2-finger panning, or quick tap undo gestures.

CoatPad is an open-source 3DCoat extension paired with a lightweight universal macOS Cocoa bridge (`arm64` and `x86_64`). It runs inside 3DCoat's own process with no external Python packages and no macOS Accessibility permission required. Gestures are only intercepted inside the 3D viewport, so UI panels, layer lists, menus, and standard notched mouse wheels keep their normal behavior.

<div align="center">
<img src="docs/screenshots/settings.png" alt="CoatPad native macOS settings panel" width="580">
</div>

<p align="center"><i>Native macOS settings window with navigation presets, gesture mapping, Procreate-style tap shortcuts, sensitivity tuning, and live multitouch monitor.</i></p>

### Default Gestures

Switch presets at any time from the macOS menu bar (**CoatPad**) or the settings window (**CoatPad > CoatPad Settings...**).

| Trackpad Gesture | Procreate / iPad Preset (default) | Blender Trackpad Preset |
| :--- | :--- | :--- |
| **Pinch (2 fingers)** | Zoom (proportional to distance) | Zoom (proportional to distance) |
| **2-finger slide** | Pan (screen space) | Orbit (rotate) |
| **Shift + 2-finger slide** | Orbit (rotate) | Pan (screen space) |
| **3-finger slide** | Orbit (rotate) | Pan (screen space) |
| **1-finger click-drag in empty space** | Orbit (native 3DCoat) | Orbit (native 3DCoat) |
| **Option (Alt) + 1-finger glide (no click)** | Orbit (rotate) | Disabled (configurable) |
| **2-finger twist** | Disabled (optional Camera Roll) | Disabled (optional Camera Roll) |
| **Force Click (haptic deep press)** | Pan while pressing deeper | Pan while pressing deeper |
| **2-finger tap** | Undo (`UNDO`) + viewport toast | Undo (`UNDO`) + viewport toast |
| **3-finger tap** | Redo (`REDO`) + viewport toast | Redo (`REDO`) + viewport toast |

### Features

- **Native macOS gesture capture**: uses AppKit `NSEvent` local monitors (`Magnify`, `Rotate`, precise `ScrollWheel`, Force Touch `Pressure` Stage 2) for smooth pinch, 2-finger navigation, and haptic Force Click Pan/Orbit/Zoom switching, plus direct macOS multitouch contact tracking for 2-finger Undo tap, 3-finger Redo tap, and 3-finger drag.
- **Direct 3DCoat camera control**: drives `coat.Camera` directly using viewport-scaled pan, Turntable (world Y-up) or free Trackball orbit, proportional exponential pinch zoom, and automatic FOV / orthographic mode preservation.
- **Procreate-style tap detection**: rejects drags, pinches, clicks, long holds, and palm contacts so 2-finger Undo and 3-finger Redo never fire accidentally during sculpting or painting.
- **Viewport-only scoping**: tracks 3DCoat's `work_area()` bounds so 2-finger scrolling inside UI panels, lists, and dialogs continues to work normally. Standard mouse wheels (`hasPreciseScrollingDeltas == false`) are untouched.
- **Zero dependencies, zero Accessibility prompt**: ships as a self-contained universal binary (`.dylib`) plus pure Python modules using 3DCoat's embedded Python 3.11.
- **Bilingual UI**: complete English and French localization loaded from external `locales/en.json` and `locales/fr.json` files.

### Compatibility

- macOS 13+ on Apple Silicon (`arm64`) and Intel (`x86_64`).
- Built-in MacBook trackpads and Apple Magic Trackpad.
- 3DCoat 2024, 2025, 2026 and 3DCoatTextura 2024, 2025, 2026.

### Installation (macOS)

1. Download and unzip `CoatPad-x.y.z-macos-universal.zip` from the [Releases](https://github.com/infinition/CoatPad/releases) page.
2. Because open-source release binaries are ad-hoc signed without a paid Apple Developer certificate, clear the macOS quarantine attribute once in Terminal and run the installer:
   ```bash
   xattr -cr CoatPad-x.y.z
   cd CoatPad-x.y.z
   ./install.sh
   ```
3. Restart 3DCoat (or 3DCoatTextura). CoatPad auto-detects `~/Documents/3DCoat*`, installs itself into `UserPrefs/Scripts/cExtensions/CoatPad`, registers itself in `startup.txt`, and adds a **CoatPad** menu to the macOS menu bar.

If your 3DCoat Documents folder is in a custom location, pass it directly:

```bash
./install.sh "/path/to/your/3DCoatDocumentsFolder"
```

To uninstall cleanly:

```bash
./uninstall.sh
```

### Build from source

Requires macOS 13+ and Xcode Command Line Tools (`clang`, `python3`).

```bash
git clone https://github.com/infinition/CoatPad.git
cd CoatPad
./scripts/build.sh --test --install
```

To also package a distributable release archive with SHA-256 checksums:

```bash
./scripts/build.sh --test --release
```

### Architecture

- `native/GestureState.{h,c}`: pure C multitouch state machine handling palm rejection, 2-finger Undo / 3-finger Redo tap classification, drag cancellation, and 3-finger centroid tracking.
- `native/CoatPadBridge.{h,m}`: Objective-C Cocoa bridge compiled as a universal `arm64 + x86_64` `.dylib`. Installs `NSEvent` local monitors, loads `MultitouchSupport.framework` dynamically with graceful fallback, manages the macOS menu bar submenu, and renders the native AppKit Settings window.
- `extension/CoatPad/`: 3DCoat `cExtension` package (`CoatPad.py`, `camera.py`, `bridge.py`, `config.py`, `i18n.py`, `locales/{en,fr}.json`).
- `tests/`: C unit tests for gesture recognition and Python unit tests for 3D camera math, config persistence, ctypes ABI roundtrips, and locale parity.

### Legal and Trademark Notice

CoatPad is an independent open-source project licensed under the [MIT License](LICENSE). It is not affiliated with, endorsed by, or sponsored by Pilgway (3DCoat), Apple Inc., or Savage Interactive Pty Ltd (Procreate).

3DCoat and 3DCoatTextura are trademarks of Pilgway. macOS, MacBook, and Magic Trackpad are trademarks of Apple Inc. Procreate is a trademark of Savage Interactive Pty Ltd. No proprietary code or assets from any third party are included in this repository.

---

<a name="francais"></a>

## Français

La navigation par defaut de 3DCoat repose sur une souris 3 boutons avec clic milieu physique, ce qui prive les utilisateurs de trackpad MacBook ou Magic Trackpad du pincement pour zoomer, du deplacement fluide a 2 doigts et des tapotements rapides pour annuler ou repeter.

CoatPad est une extension open source pour 3DCoat associee a un pont natif macOS Cocoa universel (`arm64` et `x86_64`). Elle tourne directement dans le processus de 3DCoat, sans paquet Python externe et sans demander d'autorisation Accessibilite macOS. Les gestes ne sont interceptes que dans la vue 3D : les panneaux d'interface, listes de calques, menus et molettes de souris classiques gardent leur comportement normal.

### Gestes par defaut

Vous pouvez changer de profil a tout moment depuis la barre de menus macOS (**CoatPad**) ou la fenetre de reglages (**CoatPad > Reglages CoatPad...**).

| Geste sur le trackpad | Profil Procreate / iPad (par defaut) | Profil Blender Trackpad |
| :--- | :--- | :--- |
| **Pincement (2 doigts)** | Zoom (proportionnel a la distance) | Zoom (proportionnel a la distance) |
| **Glisser a 2 doigts** | Pan (deplacement lateral) | Orbite (rotation) |
| **Maj + glisser a 2 doigts** | Orbite (rotation) | Pan (deplacement lateral) |
| **Glisser a 3 doigts** | Orbite (rotation) | Pan (deplacement lateral) |
| **Clic-glisser 1 doigt dans le vide** | Orbite (natif 3DCoat) | Orbite (natif 3DCoat) |
| **Option (Alt) + glisser 1 doigt (sans clic)** | Orbite (rotation) | Desactive (configurable) |
| **Rotation 2 doigts (twist)** | Desactive (Roulis camera optionnel) | Desactive (Roulis camera optionnel) |
| **Force Click (clic haptique fort)** | Pan tant qu'on appuie plus fort | Pan tant qu'on appuie plus fort |
| **Tapoter a 2 doigts** | Annuler (`UNDO`) + notification | Annuler (`UNDO`) + notification |
| **Tapoter a 3 doigts** | Repeter (`REDO`) + notification | Repeter (`REDO`) + notification |

### Fonctionnalites

- **Capture native des gestes macOS** : ecoute locale `NSEvent` (`Magnify`, `Rotate`, `ScrollWheel` precis, `Pressure` Force Touch niveau 2) pour le zoom par pincement, le glisser a 2 doigts et la bascule haptique Force Click (Pan / Orbite / Zoom), completee par la lecture directe des contacts multitouch pour les tapotements Annuler / Repeter et le glisser a 3 doigts.
- **Pilotage direct de la camera 3DCoat** : commande directement `coat.Camera` avec pan a l'echelle de la vue, orbite plateau (horizon droit) ou trackball libre, zoom exponentiel proportionnel et preservation automatique du FOV et du mode orthographique.
- **Tapotements style Procreate** : filtre les glissements, pincements, clics, appuis longs et contacts de paume afin d'eviter tout declenchement involontaire pendant la sculpture ou la peinture.
- **Limite a la vue 3D** : verifie la zone de travail `work_area()` de 3DCoat pour que le defilement a 2 doigts reste fonctionnel dans les panneaux, calques et fenetres. Les molettes de souris externes ne sont pas interceptees.
- **Aucune dependance, aucune permission Accessibilite** : binaire universel autonome (`.dylib`) et modules Python purs utilisant le Python 3.11 integre a 3DCoat.
- **Interface bilingue** : traduction complete en francais et en anglais via `locales/fr.json` et `locales/en.json`.

### Compatibilite

- macOS 13+ sur Apple Silicon (`arm64`) et Intel (`x86_64`).
- Trackpads integres MacBook et Apple Magic Trackpad.
- 3DCoat 2024, 2025, 2026 et 3DCoatTextura 2024, 2025, 2026.

### Installation (macOS)

1. Telechargez et decompressez `CoatPad-x.y.z-macos-universal.zip` depuis la page [Releases](https://github.com/infinition/CoatPad/releases).
2. La bibliotheque native open source etant signee en ad-hoc sans certificat Apple Developer payant, retirez l'attribut de quarantaine macOS une seule fois dans le Terminal puis lancez l'installateur :
   ```bash
   xattr -cr CoatPad-x.y.z
   cd CoatPad-x.y.z
   ./install.sh
   ```
3. Redemarrez 3DCoat (ou 3DCoatTextura). CoatPad detecte automatiquement `~/Documents/3DCoat*`, s'installe dans `UserPrefs/Scripts/cExtensions/CoatPad`, s'ajoute a `startup.txt` et ajoute un menu **CoatPad** dans la barre de menus macOS.

Si votre dossier Documents de 3DCoat se trouve a un emplacement personnalise :

```bash
./install.sh "/chemin/vers/dossier/3DCoat"
```

Pour desinstaller proprement :

```bash
./uninstall.sh
```

### Compiler depuis les sources

Necessite macOS 13+ et les outils en ligne de commande Xcode (`clang`, `python3`).

```bash
git clone https://github.com/infinition/CoatPad.git
cd CoatPad
./scripts/build.sh --test --install
```

Pour generer egalement l'archive de release `.zip` et les sommes SHA-256 :

```bash
./scripts/build.sh --test --release
```

### Mention legale et marques deposees

CoatPad est un projet open source independant distribue sous [licence MIT](LICENSE). Il n'est ni affilie, ni approuve, ni sponsorise par Pilgway (3DCoat), Apple Inc. ou Savage Interactive Pty Ltd (Procreate).

3DCoat et 3DCoatTextura sont des marques de Pilgway. macOS, MacBook et Magic Trackpad sont des marques d'Apple Inc. Procreate est une marque de Savage Interactive Pty Ltd. Aucun code ou ressource proprietaire tiers n'est inclus dans ce depot.
