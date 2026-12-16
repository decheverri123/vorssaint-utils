# Blip Drop Shelf — Comprehensive Integration Plan

This document is the complete, self-contained specification for integrating **Blip (`net.blip.macos`)** device drop targets into the Dynamic Island / Notch Drop Shelf in `vorssaint-utils`. Every file path, symbol name, line anchor, coordinate formula, localized string, and test contract below is verified against the codebase.

---

## 1. How the Notch & Drop Shelf Work Currently

Understanding the existing drop pipeline explains why Blip integrates directly into `NotchService` and `NotchFileToolsSupport` rather than introducing a separate drop window.

### 1.1 Window Host & Coordinate Space (`NotchWindowHost`, `NotchPanel`, `NotchCanvas`)
- **Floating Non-Activating Panel (`NotchPanel` in `Sources/Vorssaint/Services/Notch/NotchWindowHost.swift`):**
  - `NotchPanel` is an `NSPanel` subclass with `overlayCollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]`.
  - It floats at `normalLevel` (`NSWindow.Level.statusBar.rawValue + 1`, above menu bar status items and below native menus) or `fullscreenLevel` (`.floating`).
  - `canBecomeKey` is gated by `acceptsKeyFocus` and `canBecomeMain` is `false`. It overrides `_hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }` so Liquid Glass stays active without stealing keyboard focus from the frontmost app.
- **Flipped Canvas & Silhouette Mask (`NotchCanvas` in `NotchWindowHost.swift`):**
  - `NotchCanvas` is an `NSView` with `isFlipped == true` (origin `(0, 0)` at top-left, `+y` downward).
  - It hosts two `NotchHostingView`s: `backdrop` (`NotchBackdropPresentation`) and `host` (SwiftUI content), masked by a `CAShapeLayer` (`silhouette`) so Core Animation resizes the island independently of SwiftUI layout.
  - Content area inside the expanded island is defined by `NotchGeometry`:
    - Horizontal origin: `(size.width - content.width) / 2` where `content = geometry.contentSize(for: size)`.
    - Vertical origin: `geometry.pageTopInset` (which equals `geometry.headerTopInset + geometry.headerRowHeight + NotchLayout.spacing`).
- **Native Drag Registration:**
  - When `modules.contains(.files)` and `AppFeature.shelf.isAvailable` are true, `NotchService.updateScreen()` calls `windowHost?.setFileDropActions(NotchFileDropActions(...))`.
  - `NotchCanvas.setFileDropActions(_:)` registers `ShelfService.tileDropTypes` on `NotchCanvas` via `registerForDraggedTypes(...)`.
- **AppKit `NSDraggingDestination` Bridge:**
  - `NotchCanvas` implements `draggingEntered`, `draggingUpdated`, `draggingExited`, and `performDragOperation`:
    1. Converts `sender.draggingLocation` to `NotchCanvas` coordinates and checks `containsVisiblePoint(_:)` against `visiblePath` (including the menu bar gap above a floating capsule). If outside, exits any active drop and returns `[]`.
    2. Calls `beginDrop(sender.draggingPasteboard, localSource: sender.draggingSource != nil)`. In-app tile drags (`localSource == true` or `ShelfService.shared.isInternalDragActive == true`) are rejected here so tile reordering and batch merging stay on SwiftUI tile destinations.
    3. Calls `dropActions?.enter(pasteboard)` once on entry, `dropActions?.update?(point)` on every `draggingUpdated` and `performDragOperation` (returning `[]` / `false` if `update` returns `false`), and `dropActions?.accept(pasteboard)` on drop.

### 1.2 Global Drag Detection, Placeholder & Auto-Collapse (`ShelfService` ↔ `NotchService`)
- **Single-Shelf Routing:**
  - `NotchSupport.showsFiles(in:)` checks `isEnabled(in:) && modules(in:).contains(.files)`.
  - `NotchSupport.routesShelf(in:)` checks `showsFiles(in:) && defaults.bool(forKey: DefaultsKey.notchShelf)`.
  - When `NotchSupport.routesShelf()` is true, `ShelfService.syncWithPreferences()` hides its standalone edge, dock, and shake panels and routes drag events to `NotchService`.
- **External Drag Placeholder:**
  - `ShelfService.startDragMonitor()` installs a global `NSEvent` monitor for `.leftMouseDown`, `.leftMouseDragged`, and `.leftMouseUp`.
  - On qualifying external drags (`automaticOpenAllowed && isContentDragActive()`), it calls `NotchService.shared.fileDragChanged(true)`.
  - In `NotchService.fileDragChanged(_:internalDrag:)`: when `active && !internalDrag && NotchSupport.revealsShelfDrag() && !expanded`, it sets `dragPlaceholder = true` and `peeking = false`, expanding the island into a compact glass strip (`surfaceSize = CGSize(width: geometry.peek.width, height: geometry.safeContentTop + 66)`) and posting `.notchMascotDragMoved`.
  - When `active == false`, it clears `dragPlaceholder` and re-evaluates hover state.
- **Internal Tile Drag & Auto-Collapse:**
  - When dragging a tile out of the notch shelf, `ShelfService.beginInternalDrag(...)` calls `NotchService.shared.fileDragChanged(true, internalDrag: true)`, setting `heldDrag = true` so hover-exit monitors do not prematurely close the island.
  - As the pointer moves (`ShelfService.internalDragMoved(to:)` → `NotchService.shelfDragMoved(to:)`), once the pointer leaves the island and its child windows for `NotchSupport.closeDelay()`, `NotchService` clears `heldDrag` and calls `collapse()` (unless `pinned` or `keepsWorkingSurface` is true) so the user can drop onto underlying windows.

### 1.3 File Drop Routing & 2-Way Chooser (`NotchService`, `NotchFileToolsSupport`, `NotchFileToolsService`)
- **Pre-Drop Guard (`NotchService.canAcceptFileDrop(_:)`):**
  - Requires `acceptsUserInteraction && captureControls == nil && modules.contains(.files) && AppFeature.shelf.isAvailable && UserDefaults.standard.bool(forKey: DefaultsKey.shelfEnabled)`.
  - Also checks `!(directMediaDropWorkspace != nil && pasteboard.types?.contains(.fileURL) == true)` so an already-open media workspace handles `.fileURL` drops directly.
- **Drag Entry (`NotchService.beginFileDrop(_:)`):**
  - Calls `NotchFileToolsService.shared.mediaDropContent(for: pasteboard)` to test whether the payload qualifies for media optimization (no `NSFilePromiseReceiver` on the pasteboard, all pasteboard items are file URLs, and `NotchFileToolsSupport.optimizationTool(for: inputs)` returns `.imageCompressor` or `.videoCompressor`).
  - Sets `choosingFileDropDestination = (mediaDropContent != nil)`, resets `targetsMediaDrop = false`, and calls `open(.files, takeFocus: false)`.
- **Hover Targeting (`NotchService.updateFileDrop(at:)`):**
  - Hit-tests the canvas-space point against `NotchFileToolsSupport.mediaDropArea(in: expandedGeometry, size: surfaceSize)` (the right half of the content rect: `x: size.width / 2 + dropSpacing / 2`, `y: geometry.pageTopInset`, `width: (content.width - dropSpacing) / 2`, `height: content.height`).
  - Updates `targetsMediaDrop`. If targeted while `!NotchFileToolsService.shared.canAcceptMediaDrop` (a media or archive operation is already running), returns `false` so AppKit shows an invalid drop cursor.
- **Drop Execution (`NotchService.accept(_:)`):**
  - Reads `optimize = choosingFileDropDestination && targetsMediaDrop`, then calls `endFileDrop()` via `defer`.
  - Routes to `NotchFileToolsService.shared.openMediaDrop(pasteboard)` when `optimize` is true, or `ShelfService.shared.acceptDrop(pasteboard: pasteboard)` otherwise.
  - On success: clears `heldDrag` and `dragPlaceholder`, hides the media card if dropped to shelf, calls `open(.files)`, and triggers `reactMascot(.celebrate, patience: 30)`.

### 1.4 Drop Shelf Storage, File Promises & UI (`ShelfService`, `ShelfFilePromiseTransfer`, `NotchFilesView`)
- **Immediate vs. Promised Payloads:**
  - `ShelfService.acceptDrop(pasteboard:)` must run synchronously inside `performDragOperation` so legacy file promises remain valid.
  - If `filePromiseReceivers(from: pasteboard)` is empty, it calls `accept(pasteboard:)` synchronously (handling `.fileURL`, `.URL`, images, and text).
  - Otherwise it calls `beginPromisedFileReceive(receivers, additions: nonPromisedItems(from: pasteboard), mergeInto: nil)`.
- **Coordinated Promise Materialization (`ShelfFilePromiseTransfer`):**
  - Creates a unique incoming directory under `tempDir` and receives each `NSFilePromiseReceiver` on a serial `.utility` `OperationQueue`.
  - Validates each received URL is inside `incomingDirectory` and is not a symlink, copies it into an owner-only UUID subdirectory inside `storeDirectory` (`copyReceivedFile`) to preserve original filenames and avoid collisions, cleans up `incomingDirectory`, and delivers the resulting URLs on the main queue.
  - Respects `ShelfPersistenceSupport.maxLeaves` and surfaces localization-aware alerts (`ShelfPromiseDeliveryStrings`) on failure or capacity overflow.
- **UI States (`NotchFilesView`):**
  - Wrapped in `.notchBand(leading:trailing:)`, switching between four mutually exclusive states:
    1. **Drop Chooser (`choosesDropDestination`):** 2-column `HStack(spacing: NotchFileToolsSupport.dropSpacing)` of `dropDestination` cards (**Shelf** vs. **Optimize media**).
    2. **Media Workspace (`presentedMediaSession != nil`):** Embedded compact `MediaWorkspaceView` whose height changes call `service.refreshPresentation()`.
    3. **Empty State (`shelf.items.isEmpty`):** `NotchEmptyView` with a dashed border (`cornerRadius: 20`).
    4. **Shelf Tiles (`ShelfTilesView`, `sideways: true`):** Horizontal tile strip with leading `shelfHint` or `archiveProgress` and trailing `shelfActions` (Media tools popover + Archive `NSSavePanel`, Share `ShelfSharePickerAnchor`, and Remove Selected / Clear All `clearMenu`).

---

## 2. Architecture, File Manifest & Dependency Order

SwiftPM (`Package.swift`) auto-discovers `.swift` files under `Sources/Vorssaint/`. No `Package.swift` changes are needed.

### New File
1. `Sources/Vorssaint/Services/Shelf/BlipDropService.swift`

### Modified Files
1. `Sources/Vorssaint/Core/Defaults.swift`
2. `Sources/Vorssaint/Core/FeatureCatalog.swift`
3. `Sources/Vorssaint/UI/Settings/FeatureVisibilitySupport.swift`
4. `Sources/Vorssaint/UI/Settings/FeatureHubSettings.swift`
5. `Sources/Vorssaint/Core/ReleaseChangeAliases.swift`
6. `Sources/Vorssaint/Core/NotchFilesStrings.swift`
7. `Sources/Vorssaint/Services/Notch/NotchSupport.swift`
8. `Sources/Vorssaint/Services/Notch/NotchFileToolsSupport.swift`
9. `Sources/Vorssaint/Services/Notch/NotchService.swift`
10. `Sources/Vorssaint/UI/Notch/NotchFilesView.swift`
11. `Sources/Vorssaint/UI/Settings/ShelfSettings.swift`
12. `Tests/NotchFileToolsTests.swift`

### Dependency Order
```
Step 1: Defaults.swift + FeatureCatalog.swift + FeatureVisibilitySupport.swift
        + FeatureHubSettings.swift + ReleaseChangeAliases.swift + NotchFilesStrings.swift
   │
   ▼
Step 2: BlipDropService.swift
   │
   ▼
Step 3: NotchSupport.swift + NotchFileToolsSupport.swift
   │
   ▼
Step 4: NotchService.swift
   │
   ▼
Step 5: NotchFilesView.swift + ShelfSettings.swift
   │
   ▼
Step 6: Tests/NotchFileToolsTests.swift ──► swift test & ./build.sh
```

---

## 3. Pre-Implementation Verification (When Blip Is Installed)

Blip (`net.blip.macos`) is a menu bar utility (`LSUIElement`) with a macOS Share Extension (`net.blip.macos.share`) and no public CLI or AppleScript dictionary. Before testing Tier 2 (`AXUIElement` auto-select) on a Mac with `/Applications/Blip.app`, run:

```bash
defaults read /Applications/Blip.app/Contents/Info.plist CFBundleIdentifier
ls -la /Applications/Blip.app/Contents/PlugIns/
defaults read /Applications/Blip.app/Contents/PlugIns/*.appex/Contents/Info.plist CFBundleIdentifier
defaults read /Applications/Blip.app/Contents/Info.plist CFBundleURLTypes 2>/dev/null || echo "No URL schemes"
```

---

## 4. Step-by-Step Implementation Tasks

### Task 1: `Sources/Vorssaint/Core/Defaults.swift`

1. Inside `enum DefaultsKey`, immediately after `static let shelfAutomaticExclusions` (around line 225), add:
```swift
    static let shelfBlipEnabled = "shelfBlipEnabled"
    static let shelfBlipTargets = "shelfBlipTargets"                 // JSON-encoded [BlipDeviceTarget]
    static let shelfBlipAutoSend = "shelfBlipAutoSend"               // attempt AXUIElement device selection after opening Blip share sheet
    static let shelfBlipCloseAfterSend = "shelfBlipCloseAfterSend"   // close the notch after dispatching to Blip
```
2. Inside `Defaults.registeredDefaults`, immediately after `DefaultsKey.shelfAutomaticExclusions: [String](),` (around line 1429), add:
```swift
        DefaultsKey.shelfBlipEnabled: false,
        DefaultsKey.shelfBlipTargets: "[]",
        DefaultsKey.shelfBlipAutoSend: true,
        DefaultsKey.shelfBlipCloseAfterSend: false,
```
**Why `String` `"[]"` instead of `Data()`:** `SettingsBackupSupport.valueLooksRight(_:_:)` validates exported defaults, and `@AppStorage(DefaultsKey.shelfBlipTargets)` binds directly to `String`.

---

### Task 2: `AppFeature.blip` Registration & Exhaustive Switch Sites

1. **`Sources/Vorssaint/Core/FeatureCatalog.swift`:**
   - In `enum AppFeature: String, CaseIterable` (under `// Clipboard and files`), add `blip` after `shelf`:
     ```swift
     case clipboardHistory, pastePlain, finderCutPaste, finderRename, shelf, blip, urlCleaner,
          diskImageInstaller
     ```
   - In `var group: FeatureGroup`: add `.blip` to the `.clipboardFiles` case.
   - In `var symbolName: String`: add `case .blip: return "paperplane.fill"`.
   - In `var enabledKeys: [String]`: add `case .blip: return [DefaultsKey.shelfBlipEnabled]`.
   - In `var permissions: [AppPermission]`: add `.blip` to the `return []` group (Accessibility is only optional for Tier 2 auto-select, not required for the feature to work).
   - In `var installedByDefault: Bool`: add `.blip` to the `return true` list so `AppFeature.blip.isAvailable` is `true` out of the box (the feature still remains off until the user enables `shelfBlipEnabled` in Settings → Shelf).

2. **`Sources/Vorssaint/UI/Settings/FeatureVisibilitySupport.swift`:**
   - Around line 371 (`FeatureSettingsDestination` switch): add `case .blip: return FeatureSettingsDestination(.shelf)`.
   - Around line 470 (`case .shelf: return [.shelf]`): update to `case .shelf: return [.shelf, .blip]`.

3. **`Sources/Vorssaint/UI/Settings/FeatureHubSettings.swift`:**
   - Around line 1168 (feature title switch): add `case .blip: return FeatureStrings.notchFiles(language).blipSectionTitle`.
   - Around line 1255 (feature description switch): add `case .blip: return FeatureStrings.notchFiles(L10n.shared.language).blipEnableDescription`.

4. **`Sources/Vorssaint/Core/ReleaseChangeAliases.swift`:**
   - Around line 98 (aliases switch): add:
     ```swift
     case .blip: return ["blip", "blip drop", "send to device", "device drop"]
     ```

---

### Task 3: `Sources/Vorssaint/Core/NotchFilesStrings.swift`

Add these 12 `let` properties to `struct NotchFilesStrings` right after `let resumeMedia: String`:
```swift
    let blipSectionTitle: String
    let blipEnable: String
    let blipEnableDescription: String
    let blipDevicesHeader: String
    let blipAddDevice: String
    let blipDeviceNamePlaceholder: String
    let blipDeviceIdentifierPlaceholder: String
    let blipAutoSend: String
    let blipAutoSendDescription: String
    let blipCloseAfterSend: String
    let blipNotInstalled: String
    let blipAccessibilityNeeded: String
```

**CRITICAL CONSTRAINT:** `Tests/NotchFileToolsTests.swift` reflects `NotchFilesStrings` with `Mirror` across all 15 `AppLanguage` cases and asserts every `String` property is non-empty and contains **NO** `"—"` (em-dash). Populate all 15 cases in `FeatureStrings.notchFiles(_:)` with these exact values:

- **`.enUS`:**
  - `blipSectionTitle`: `"Blip"`
  - `blipEnable`: `"Show Blip devices on the drop shelf"`
  - `blipEnableDescription`: `"Dragging files to the Dynamic Island reveals your configured Blip devices as drop targets."`
  - `blipDevicesHeader`: `"Devices"`
  - `blipAddDevice`: `"Add Device…"`
  - `blipDeviceNamePlaceholder`: `"Device name (e.g. Danny's Mac mini)"`
  - `blipDeviceIdentifierPlaceholder`: `"Match text (optional, defaults to name)"`
  - `blipAutoSend`: `"Automatically select device in Blip"`
  - `blipAutoSendDescription`: `"Uses Accessibility to select the matching device in Blip's share sheet."`
  - `blipCloseAfterSend`: `"Close Dynamic Island after sending"`
  - `blipNotInstalled`: `"Blip (net.blip.macos) is not installed on this Mac."`
  - `blipAccessibilityNeeded`: `"Grant Accessibility permission so Vorssaint can auto-select the device in Blip."`
- **`.ptBR`:**
  - `blipSectionTitle`: `"Blip"`
  - `blipEnable`: `"Mostrar dispositivos Blip na prateleira"`
  - `blipEnableDescription`: `"Arrastar arquivos para o Dynamic Island revela seus dispositivos Blip configurados como destinos."`
  - `blipDevicesHeader`: `"Dispositivos"`
  - `blipAddDevice`: `"Adicionar dispositivo…"`
  - `blipDeviceNamePlaceholder`: `"Nome do dispositivo (ex: Mac mini)"`
  - `blipDeviceIdentifierPlaceholder`: `"Texto de correspondência (opcional)"`
  - `blipAutoSend`: `"Selecionar dispositivo automaticamente no Blip"`
  - `blipAutoSendDescription`: `"Usa Acessibilidade para selecionar o dispositivo correspondente na folha de compartilhamento do Blip."`
  - `blipCloseAfterSend`: `"Fechar o Dynamic Island após enviar"`
  - `blipNotInstalled`: `"Blip (net.blip.macos) não está instalado neste Mac."`
  - `blipAccessibilityNeeded`: `"Conceda permissão de Acessibilidade para selecionar o dispositivo automaticamente no Blip."`
- **`.es`:**
  - `blipSectionTitle`: `"Blip"`
  - `blipEnable`: `"Mostrar dispositivos Blip en el estante"`
  - `blipEnableDescription`: `"Al arrastrar archivos al Dynamic Island, tus dispositivos Blip configurados aparecen como destinos."`
  - `blipDevicesHeader`: `"Dispositivos"`
  - `blipAddDevice`: `"Añadir dispositivo…"`
  - `blipDeviceNamePlaceholder`: `"Nombre del dispositivo (ej. Mac mini)"`
  - `blipDeviceIdentifierPlaceholder`: `"Texto de coincidencia (opcional)"`
  - `blipAutoSend`: `"Seleccionar dispositivo automáticamente en Blip"`
  - `blipAutoSendDescription`: `"Usa Accesibilidad para seleccionar el dispositivo correspondiente en la hoja de compartir de Blip."`
  - `blipCloseAfterSend`: `"Cerrar el Dynamic Island después de enviar"`
  - `blipNotInstalled`: `"Blip (net.blip.macos) no está instalado en este Mac."`
  - `blipAccessibilityNeeded`: `"Concede permiso de Accesibilidad para seleccionar el dispositivo automáticamente en Blip."`
- **`.sk`:**
  - `blipSectionTitle`: `"Blip"`
  - `blipEnable`: `"Zobraziť zariadenia Blip na poličke"`
  - `blipEnableDescription`: `"Potiahnutím súborov na Dynamic Island sa zobrazia vaše nastavené zariadenia Blip ako ciele."`
  - `blipDevicesHeader`: `"Zariadenia"`
  - `blipAddDevice`: `"Pridať zariadenie…"`
  - `blipDeviceNamePlaceholder`: `"Názov zariadenia (napr. Mac mini)"`
  - `blipDeviceIdentifierPlaceholder`: `"Text na zhodu (voliteľné)"`
  - `blipAutoSend`: `"Automaticky vybrať zariadenie v Blip"`
  - `blipAutoSendDescription`: `"Používa Prístupnosť na výber zodpovedajúceho zariadenia v zdieľacom hárku Blip."`
  - `blipCloseAfterSend`: `"Zavrieť Dynamic Island po odoslaní"`
  - `blipNotInstalled`: `"Blip (net.blip.macos) nie je na tomto Macu nainštalovaný."`
  - `blipAccessibilityNeeded`: `"Udeľte povolenie Prístupnosť, aby bolo možné automaticky vybrať zariadenie v Blip."`
- **`.de`:**
  - `blipSectionTitle`: `"Blip"`
  - `blipEnable`: `"Blip-Geräte auf der Ablage anzeigen"`
  - `blipEnableDescription`: `"Beim Ziehen von Dateien auf das Dynamic Island werden deine konfigurierten Blip-Geräte als Ziele angezeigt."`
  - `blipDevicesHeader`: `"Geräte"`
  - `blipAddDevice`: `"Gerät hinzufügen…"`
  - `blipDeviceNamePlaceholder`: `"Gerätename (z. B. Mac mini)"`
  - `blipDeviceIdentifierPlaceholder`: `"Suchtext (optional, Standard ist der Name)"`
  - `blipAutoSend`: `"Gerät in Blip automatisch auswählen"`
  - `blipAutoSendDescription`: `"Verwendet die Bedienungshilfen, um das passende Gerät im Blip-Teilen-Dialog auszuwählen."`
  - `blipCloseAfterSend`: `"Dynamic Island nach dem Senden schließen"`
  - `blipNotInstalled`: `"Blip (net.blip.macos) ist auf diesem Mac nicht installiert."`
  - `blipAccessibilityNeeded`: `"Erteile die Bedienungshilfen-Berechtigung, um das Gerät in Blip automatisch auszuwählen."`
- **`.fr`:**
  - `blipSectionTitle`: `"Blip"`
  - `blipEnable`: `"Afficher les appareils Blip sur l’étagère"`
  - `blipEnableDescription`: `"Faire glisser des fichiers vers le Dynamic Island révèle vos appareils Blip configurés comme cibles."`
  - `blipDevicesHeader`: `"Appareils"`
  - `blipAddDevice`: `"Ajouter un appareil…"`
  - `blipDeviceNamePlaceholder`: `"Nom de l’appareil (ex. Mac mini)"`
  - `blipDeviceIdentifierPlaceholder`: `"Texte de correspondance (optionnel)"`
  - `blipAutoSend`: `"Sélectionner l’appareil automatiquement dans Blip"`
  - `blipAutoSendDescription`: `"Utilise l’Accessibilité pour sélectionner l’appareil correspondant dans la feuille de partage Blip."`
  - `blipCloseAfterSend`: `"Fermer le Dynamic Island après l’envoi"`
  - `blipNotInstalled`: `"Blip (net.blip.macos) n’est pas installé sur ce Mac."`
  - `blipAccessibilityNeeded`: `"Accordez l’autorisation d’Accessibilité pour sélectionner automatiquement l’appareil dans Blip."`
- **`.it`:**
  - `blipSectionTitle`: `"Blip"`
  - `blipEnable`: `"Mostra dispositivi Blip sullo scaffale"`
  - `blipEnableDescription`: `"Trascinare file su Dynamic Island mostra i tuoi dispositivi Blip configurati come destinazioni."`
  - `blipDevicesHeader`: `"Dispositivi"`
  - `blipAddDevice`: `"Aggiungi dispositivo…"`
  - `blipDeviceNamePlaceholder`: `"Nome dispositivo (es. Mac mini)"`
  - `blipDeviceIdentifierPlaceholder`: `"Testo di corrispondenza (opzionale)"`
  - `blipAutoSend`: `"Seleziona automaticamente il dispositivo in Blip"`
  - `blipAutoSendDescription`: `"Usa l’Accessibilità per selezionare il dispositivo corrispondente nel foglio di condivisione di Blip."`
  - `blipCloseAfterSend`: `"Chiudi Dynamic Island dopo l’invio"`
  - `blipNotInstalled`: `"Blip (net.blip.macos) non è installato su questo Mac."`
  - `blipAccessibilityNeeded`: `"Concedi il permesso di Accessibilità per selezionare automaticamente il dispositivo in Blip."`
- **`.ru`:**
  - `blipSectionTitle`: `"Blip"`
  - `blipEnable`: `"Показывать устройства Blip на полке"`
  - `blipEnableDescription`: `"При перетаскивании файлов на вырез настроенные устройства Blip отображаются как цели."`
  - `blipDevicesHeader`: `"Устройства"`
  - `blipAddDevice`: `"Добавить устройство…"`
  - `blipDeviceNamePlaceholder`: `"Имя устройства (например, Mac mini)"`
  - `blipDeviceIdentifierPlaceholder`: `"Текст для совпадения (необязательно)"`
  - `blipAutoSend`: `"Автоматически выбирать устройство в Blip"`
  - `blipAutoSendDescription`: `"Использует Универсальный доступ для выбора подходящего устройства в окне отправки Blip."`
  - `blipCloseAfterSend`: `"Закрывать островок после отправки"`
  - `blipNotInstalled`: `"Blip (net.blip.macos) не установлен на этом Mac."`
  - `blipAccessibilityNeeded`: `"Предоставьте доступ к Универсальному доступу для автовыбора устройства в Blip."`
- **`.tr`:**
  - `blipSectionTitle`: `"Blip"`
  - `blipEnable`: `"Blip aygıtlarını rafta göster"`
  - `blipEnableDescription`: `"Dosyaları adaya sürüklediğinizde yapılandırılmış Blip aygıtlarınız hedef olarak görünür."`
  - `blipDevicesHeader`: `"Aygıtlar"`
  - `blipAddDevice`: `"Aygıt ekle…"`
  - `blipDeviceNamePlaceholder`: `"Aygıt adı (örn. Mac mini)"`
  - `blipDeviceIdentifierPlaceholder`: `"Eşleşme metni (isteğe bağlı)"`
  - `blipAutoSend`: `"Blip içinde aygıtı otomatik seç"`
  - `blipAutoSendDescription`: `"Blip paylaşım sayfasında eşleşen aygıtı seçmek için Erişilebilirlik kullanır."`
  - `blipCloseAfterSend`: `"Gönderdikten sonra adayı kapat"`
  - `blipNotInstalled`: `"Blip (net.blip.macos) bu Mac’te yüklü değil."`
  - `blipAccessibilityNeeded`: `"Blip içinde aygıtı otomatik seçmek için Erişilebilirlik izni verin."`
- **`.ja`:**
  - `blipSectionTitle`: `"Blip"`
  - `blipEnable`: `"シェルフに Blip デバイスを表示"`
  - `blipEnableDescription`: `"ファイルをDynamic Islandへドラッグすると、設定済みの Blip デバイスがドロップ先として表示されます。"`
  - `blipDevicesHeader`: `"デバイス"`
  - `blipAddDevice`: `"デバイスを追加…"`
  - `blipDeviceNamePlaceholder`: `"デバイス名（例: Mac mini）"`
  - `blipDeviceIdentifierPlaceholder`: `"一致テキスト（省略時はデバイス名）"`
  - `blipAutoSend`: `"Blip でデバイスを自動選択"`
  - `blipAutoSendDescription`: `"アクセシビリティを使用して Blip の共有シートで一致するデバイスを選択します。"`
  - `blipCloseAfterSend`: `"送信後にDynamic Islandを閉じる"`
  - `blipNotInstalled`: `"Blip (net.blip.macos) はこの Mac にインストールされていません。"`
  - `blipAccessibilityNeeded`: `"Blip でデバイスを自動選択するにはアクセシビリティ権限を許可してください。"`
- **`.ko`:**
  - `blipSectionTitle`: `"Blip"`
  - `blipEnable`: `"선반에 Blip 기기 표시"`
  - `blipEnableDescription`: `"Dynamic Island로 파일을 드래그하면 설정된 Blip 기기가 드롭 대상으로 표시됩니다."`
  - `blipDevicesHeader`: `"기기"`
  - `blipAddDevice`: `"기기 추가…"`
  - `blipDeviceNamePlaceholder`: `"기기 이름 (예: Mac mini)"`
  - `blipDeviceIdentifierPlaceholder`: `"일치 텍스트 (선택 사항)"`
  - `blipAutoSend`: `"Blip에서 기기 자동 선택"`
  - `blipAutoSendDescription`: `"손쉬운 사용을 통해 Blip 공유 시트에서 일치하는 기기를 선택합니다."`
  - `blipCloseAfterSend`: `"전송 후 Dynamic Island 닫기"`
  - `blipNotInstalled`: `"이 Mac에 Blip (net.blip.macos)이 설치되어 있지 않습니다."`
  - `blipAccessibilityNeeded`: `"Blip에서 기기를 자동으로 선택하려면 손쉬운 사용 권한을 허용하세요."`
- **`.zhHans`:**
  - `blipSectionTitle`: `"Blip"`
  - `blipEnable`: `"在暂存架上显示 Blip 设备"`
  - `blipEnableDescription`: `"将文件拖到灵动岛时，显示已配置的 Blip 设备作为投放目标。"`
  - `blipDevicesHeader`: `"设备"`
  - `blipAddDevice`: `"添加设备…"`
  - `blipDeviceNamePlaceholder`: `"设备名称（例如 Mac mini）"`
  - `blipDeviceIdentifierPlaceholder`: `"匹配文本（可选，默认使用名称）"`
  - `blipAutoSend`: `"在 Blip 中自动选择设备"`
  - `blipAutoSendDescription`: `"使用辅助功能在 Blip 共享表单中选择匹配的设备。"`
  - `blipCloseAfterSend`: `"发送后关闭灵动岛"`
  - `blipNotInstalled`: `"此 Mac 上未安装 Blip (net.blip.macos)。"`
  - `blipAccessibilityNeeded`: `"请授予辅助功能权限，以便在 Blip 中自动选择设备。"`
- **`.zhTW`:**
  - `blipSectionTitle`: `"Blip"`
  - `blipEnable`: `"在暫存架上顯示 Blip 裝置"`
  - `blipEnableDescription`: `"將檔案拖曳到動態島時，顯示已設定的 Blip 裝置作為放置目標。"`
  - `blipDevicesHeader`: `"裝置"`
  - `blipAddDevice`: `"加入裝置…"`
  - `blipDeviceNamePlaceholder`: `"裝置名稱（例如 Mac mini）"`
  - `blipDeviceIdentifierPlaceholder`: `"比對文字（選填，預設為名稱）"`
  - `blipAutoSend`: `"在 Blip 中自動選取裝置"`
  - `blipAutoSendDescription`: `"使用輔助使用在 Blip 分享表單中選取相符的裝置。"`
  - `blipCloseAfterSend`: `"傳送後關閉動態島"`
  - `blipNotInstalled`: `"此 Mac 尚未安裝 Blip (net.blip.macos)。"`
  - `blipAccessibilityNeeded`: `"請授予輔助使用權限，以便在 Blip 中自動選取裝置。"`
- **`.zhHK`:**
  - `blipSectionTitle`: `"Blip"`
  - `blipEnable`: `"在暫存架上顯示 Blip 裝置"`
  - `blipEnableDescription`: `"將檔案拖曳到動態島時，顯示已設定的 Blip 裝置作為放置目標。"`
  - `blipDevicesHeader`: `"裝置"`
  - `blipAddDevice`: `"新增裝置…"`
  - `blipDeviceNamePlaceholder`: `"裝置名稱（例如 Mac mini）"`
  - `blipDeviceIdentifierPlaceholder`: `"配對文字（選填，預設為名稱）"`
  - `blipAutoSend`: `"在 Blip 中自動選擇裝置"`
  - `blipAutoSendDescription`: `"使用輔助使用在 Blip 分享表格中選擇相符的裝置。"`
  - `blipCloseAfterSend`: `"傳送後關閉動態島"`
  - `blipNotInstalled`: `"此 Mac 未安裝 Blip (net.blip.macos)。"`
  - `blipAccessibilityNeeded`: `"請授予輔助使用權限，以便在 Blip 中自動選擇裝置。"`
- **`.uk`:**
  - `blipSectionTitle`: `"Blip"`
  - `blipEnable`: `"Показувати пристрої Blip на полиці"`
  - `blipEnableDescription`: `"Під час перетягування файлів на Dynamic Island налаштовані пристрої Blip відображаються як цілі."`
  - `blipDevicesHeader`: `"Пристрої"`
  - `blipAddDevice`: `"Додати пристрій…"`
  - `blipDeviceNamePlaceholder`: `"Назва пристрою (напр. Mac mini)"`
  - `blipDeviceIdentifierPlaceholder`: `"Текст для збігу (необов’язково)"`
  - `blipAutoSend`: `"Автоматично вибирати пристрій у Blip"`
  - `blipAutoSendDescription`: `"Використовує Доступність для вибору відповідного пристрою у вікні спільного доступу Blip."`
  - `blipCloseAfterSend`: `"Закривати Dynamic Island після надсилання"`
  - `blipNotInstalled`: `"Blip (net.blip.macos) не встановлено на цьому Mac."`
  - `blipAccessibilityNeeded`: `"Надайте дозвіл Доступності, щоб автоматично вибирати пристрій у Blip."`

---

### Task 4: Create `Sources/Vorssaint/Services/Shelf/BlipDropService.swift`

Create this file with the following complete implementation:

```swift
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import ApplicationServices
import Foundation
import OSLog

struct BlipDeviceTarget: Codable, Equatable, Identifiable, Hashable, Sendable {
    var id: UUID
    var name: String
    var deviceIdentifier: String?
    var symbolName: String
    var isEnabled: Bool

    init(id: UUID = UUID(),
         name: String,
         deviceIdentifier: String? = nil,
         symbolName: String = "paperplane.fill",
         isEnabled: Bool = true) {
        self.id = id
        self.name = name
        self.deviceIdentifier = deviceIdentifier
        self.symbolName = symbolName
        self.isEnabled = isEnabled
    }

    var effectiveMatchString: String {
        if let custom = deviceIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

final class BlipDropService: NSObject, NSSharingServiceDelegate {
    static let shared = BlipDropService()
    static let blipBundleIdentifier = "net.blip.macos"
    static let blipShareExtensionIdentifier = "net.blip.macos.share"

    private let logger = Logger(subsystem: "com.vorssaint.utils", category: "BlipDrop")
    private let promiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.vorssaint.utils.blip-file-promises"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 2
        return queue
    }()
    private var activeTempDirectories: [ObjectIdentifier: URL] = [:]

    private override init() {
        super.init()
    }

    // MARK: - Codec & Availability

    static func decodeTargets(from raw: String) -> [BlipDeviceTarget] {
        guard let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([BlipDeviceTarget].self, from: data) else {
            return []
        }
        return decoded
    }

    static func encodeTargets(_ targets: [BlipDeviceTarget]) -> String {
        guard let data = try? JSONEncoder().encode(targets),
              let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }

    static func enabledTargets(from raw: String) -> [BlipDeviceTarget] {
        decodeTargets(from: raw).filter {
            $0.isEnabled && !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var isBlipInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.blipBundleIdentifier) != nil
    }

    func configuredTargets(in defaults: UserDefaults = .standard) -> [BlipDeviceTarget] {
        Self.enabledTargets(from: defaults.string(forKey: DefaultsKey.shelfBlipTargets) ?? "[]")
    }

    func isAvailableForDrop(in defaults: UserDefaults = .standard) -> Bool {
        AppFeature.blip.isAvailable(in: defaults)
            && defaults.bool(forKey: DefaultsKey.shelfBlipEnabled)
            && !configuredTargets(in: defaults).isEmpty
            && isBlipInstalled
    }

    // MARK: - Pasteboard Dispatch

    func send(pasteboard: NSPasteboard, to target: BlipDeviceTarget) -> Bool {
        guard isBlipInstalled else {
            logger.error("Blip is not installed; aborting drop to \(target.name, privacy: .public)")
            return false
        }

        let directURLs = ShelfService.shared.fileURLs(from: pasteboard)
        if !directURLs.isEmpty {
            return dispatch(urls: directURLs, to: target, temporaryDirectory: nil)
        }

        guard let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil)
            as? [NSFilePromiseReceiver], !receivers.isEmpty else {
            logger.info("No file URLs or file promises found on pasteboard for Blip")
            return false
        }

        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("vorssaint-blip-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        } catch {
            logger.error("Failed to create Blip staging directory: \(error.localizedDescription, privacy: .public)")
            return false
        }

        let group = DispatchGroup()
        let lock = NSLock()
        var materialized: [URL] = []
        for receiver in receivers {
            group.enter()
            receiver.receivePromisedFiles(atDestination: stagingDir, options: [:], operationQueue: promiseQueue) { url, error in
                defer { group.leave() }
                if let error {
                    self.logger.error("Promise materialization error: \(error.localizedDescription, privacy: .public)")
                    return
                }
                lock.lock()
                materialized.append(url)
                lock.unlock()
            }
        }

        group.notify(queue: .main) { [weak self] in
            guard let self else {
                try? FileManager.default.removeItem(at: stagingDir)
                return
            }
            lock.lock()
            let urls = materialized
            lock.unlock()
            guard !urls.isEmpty else {
                try? FileManager.default.removeItem(at: stagingDir)
                return
            }
            if !self.dispatch(urls: urls, to: target, temporaryDirectory: stagingDir) {
                try? FileManager.default.removeItem(at: stagingDir)
            }
        }
        return true
    }

    // MARK: - Tier 1 (NSSharingService + NSWorkspace Fallback)

    @discardableResult
    private func dispatch(urls: [URL], to target: BlipDeviceTarget, temporaryDirectory: URL?) -> Bool {
        guard !urls.isEmpty else { return false }

        if let service = findBlipSharingService(for: urls) {
            if let temporaryDirectory {
                activeTempDirectories[ObjectIdentifier(service)] = temporaryDirectory
            }
            service.delegate = self
            service.perform(withItems: urls)
            logger.info("Dispatched \(urls.count) item(s) to Blip Share Extension for \(target.name, privacy: .public)")
            if UserDefaults.standard.bool(forKey: DefaultsKey.shelfBlipAutoSend) {
                attemptAutoSelect(target: target)
            }
            return true
        }

        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.blipBundleIdentifier) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: config) { [weak self] _, error in
                if let error {
                    self?.logger.error("NSWorkspace open fallback failed: \(error.localizedDescription, privacy: .public)")
                }
            }
            if let temporaryDirectory {
                DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
                    try? FileManager.default.removeItem(at: temporaryDirectory)
                }
            }
            logger.info("Used NSWorkspace fallback to open \(urls.count) item(s) in Blip")
            return true
        }

        return false
    }

    private func findBlipSharingService(for items: [URL]) -> NSSharingService? {
        if let exact = NSSharingService(named: NSSharingService.Name(Self.blipShareExtensionIdentifier)) {
            return exact
        }
        let candidates = NSSharingService.sharingServices(forItems: items)
        return candidates.first { service in
            service.title.localizedCaseInsensitiveContains("Blip")
                || service.menuItemTitle.localizedCaseInsensitiveContains("Blip")
        }
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        cleanupTempDirectory(for: sharingService, delay: 10)
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: any Error) {
        logger.error("Blip share service failed: \(error.localizedDescription, privacy: .public)")
        cleanupTempDirectory(for: sharingService, delay: 2)
    }

    private func cleanupTempDirectory(for sharingService: NSSharingService, delay: TimeInterval) {
        let key = ObjectIdentifier(sharingService)
        guard let directory = activeTempDirectories.removeValue(forKey: key) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    // MARK: - Tier 2 (Optional AXUIElement Auto-Select)

    private func attemptAutoSelect(target: BlipDeviceTarget) {
        guard AXIsProcessTrusted() else {
            logger.info("Accessibility not granted; skipping Blip AX auto-select")
            return
        }
        let matchText = target.effectiveMatchString
        guard !matchText.isEmpty else { return }
        pollAndSelect(matchText: matchText, attemptsRemaining: 20)
    }

    private func pollAndSelect(matchText: String, attemptsRemaining: Int) {
        guard attemptsRemaining > 0 else {
            logger.info("Blip AX auto-select timed out without matching '\(matchText, privacy: .public)'")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self else { return }
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: Self.blipShareExtensionIdentifier)
                + NSRunningApplication.runningApplications(withBundleIdentifier: Self.blipBundleIdentifier)
            for app in apps {
                let appElement = AXUIElementCreateApplication(app.processIdentifier)
                if let match = self.findElement(matching: matchText, in: appElement, depth: 0) {
                    AXUIElementPerformAction(match, kAXPressAction as CFString)
                    self.logger.info("Selected Blip target '\(matchText, privacy: .public)' via Accessibility")
                    if let sendButton = self.findElement(matching: "Send", in: appElement, depth: 0) {
                        AXUIElementPerformAction(sendButton, kAXPressAction as CFString)
                    }
                    return
                }
            }
            self.pollAndSelect(matchText: matchText, attemptsRemaining: attemptsRemaining - 1)
        }
    }

    private func findElement(matching needle: String, in root: AXUIElement, depth: Int) -> AXUIElement? {
        guard depth < 8 else { return nil }
        let attributes: [String] = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute]
        for attribute in attributes {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(root, attribute as CFString, &value) == .success,
               let text = value as? String,
               text.localizedCaseInsensitiveContains(needle) {
                return root
            }
        }
        var childrenRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXChildrenAttribute as CFString, &childrenRef) == .success,
              let children = childrenRef as? [AXUIElement] else {
            return nil
        }
        for child in children {
            if let found = findElement(matching: needle, in: child, depth: depth + 1) {
                return found
            }
        }
        return nil
    }
}
```

---

### Task 5: Drop Geometry & Routing (`NotchSupport.swift` + `NotchFileToolsSupport.swift`)

1. **`Sources/Vorssaint/Services/Notch/NotchSupport.swift`** (right after `revealsShelfDrag(in:)` around line 2076):
   ```swift
   static func routesBlip(in defaults: UserDefaults = .standard) -> Bool {
       showsFiles(in: defaults)
           && AppFeature.blip.isAvailable(in: defaults)
           && defaults.bool(forKey: DefaultsKey.shelfBlipEnabled)
   }
   ```

2. **`Sources/Vorssaint/Services/Notch/NotchFileToolsSupport.swift`:**
   Keep `mediaDropArea(in:size:)` untouched so existing `NotchFileToolsTests.dropGeometryContracts` continues to pass. Add the following types and functions inside `Sources/Vorssaint/Services/Notch/NotchFileToolsSupport.swift`:
   ```swift
   enum NotchFileDropDestination: Equatable, Identifiable {
       case shelf
       case optimizeMedia
       case blip(BlipDeviceTarget)

       var id: String {
           switch self {
           case .shelf: return "shelf"
           case .optimizeMedia: return "optimizeMedia"
           case .blip(let target): return "blip.\(target.id.uuidString)"
           }
       }
   }

   struct NotchFileDropSlot: Equatable {
       let destination: NotchFileDropDestination
       let rect: CGRect
   }
   ```
   And inside `enum NotchFileToolsSupport`:
   ```swift
   static func dropDestinations(canOptimizeMedia: Bool,
                                blipTargets: [BlipDeviceTarget]) -> [NotchFileDropDestination] {
       var destinations: [NotchFileDropDestination] = [.shelf]
       if canOptimizeMedia {
           destinations.append(.optimizeMedia)
       }
       destinations.append(contentsOf: blipTargets.map { .blip($0) })
       return destinations
   }

   /// Computes hit-test rects in `NotchCanvas` flipped coordinates matching `NotchFilesView`:
   /// - 1–3 destinations: 1 row of N equal-width columns
   /// - 4+ destinations: 2 rows of `ceil(N / 2)` equal-width columns
   static func dropSlots(for destinations: [NotchFileDropDestination],
                         in geometry: NotchGeometry,
                         size: CGSize) -> [NotchFileDropSlot] {
       guard !destinations.isEmpty else { return [] }
       let content = geometry.contentSize(for: size)
       let originX = (size.width - content.width) / 2
       let originY = geometry.pageTopInset

       let rows = destinations.count <= 3 ? 1 : 2
       let columns = rows == 1 ? destinations.count : Int(ceil(Double(destinations.count) / 2.0))
       let totalHSpacing = dropSpacing * CGFloat(max(0, columns - 1))
       let totalVSpacing = dropSpacing * CGFloat(max(0, rows - 1))
       let cardWidth = max(0, (content.width - totalHSpacing) / CGFloat(columns))
       let cardHeight = max(0, (content.height - totalVSpacing) / CGFloat(rows))

       return destinations.enumerated().map { index, destination in
           let row = index / columns
           let column = index % columns
           let x = originX + CGFloat(column) * (cardWidth + dropSpacing)
           let y = originY + CGFloat(row) * (cardHeight + dropSpacing)
           return NotchFileDropSlot(destination: destination,
                                    rect: CGRect(x: x, y: y, width: cardWidth, height: cardHeight))
       }
   }

   static func dropDestination(at point: CGPoint,
                               slots: [NotchFileDropSlot]) -> NotchFileDropDestination? {
       slots.first { $0.rect.contains(point) }?.destination
   }
   ```

---

### Task 6: `Sources/Vorssaint/Services/Notch/NotchService.swift`

1. **Replace `targetsMediaDrop` stored property (around line 134) with:**
   ```swift
   @Published private(set) var choosingFileDropDestination = false
   @Published private(set) var availableFileDropDestinations: [NotchFileDropDestination] = []
   @Published private(set) var selectedFileDropDestination: NotchFileDropDestination?

   var targetsMediaDrop: Bool {
       selectedFileDropDestination == .optimizeMedia
   }
   ```

2. **Update `beginFileDrop(_:)`, `updateFileDrop(at:)`, `endFileDrop()`, and `accept(_:)` (around lines 2305–2346):**
   ```swift
   func beginFileDrop(_ pasteboard: NSPasteboard) {
       guard canAcceptFileDrop(pasteboard) else { return }
       let canOptimize = NotchFileToolsService.shared.mediaDropContent(for: pasteboard) != nil
       let blipTargets = NotchSupport.routesBlip() && BlipDropService.shared.isAvailableForDrop()
           ? BlipDropService.shared.configuredTargets()
           : []
       let destinations = NotchFileToolsSupport.dropDestinations(
           canOptimizeMedia: canOptimize,
           blipTargets: blipTargets
       )
       availableFileDropDestinations = destinations
       choosingFileDropDestination = destinations.count > 1
       selectedFileDropDestination = nil
       open(.files, takeFocus: false)
   }

   @discardableResult
   func updateFileDrop(at point: CGPoint) -> Bool {
       guard choosingFileDropDestination else {
           if selectedFileDropDestination != nil { selectedFileDropDestination = nil }
           return true
       }
       let slots = NotchFileToolsSupport.dropSlots(
           for: availableFileDropDestinations,
           in: expandedGeometry,
           size: surfaceSize
       )
       let targeted = NotchFileToolsSupport.dropDestination(at: point, slots: slots)
       if selectedFileDropDestination != targeted {
           selectedFileDropDestination = targeted
       }
       if targeted == .optimizeMedia {
           return NotchFileToolsService.shared.canAcceptMediaDrop
       }
       return true
   }

   func endFileDrop() {
       let changed = choosingFileDropDestination || selectedFileDropDestination != nil || !availableFileDropDestinations.isEmpty
       choosingFileDropDestination = false
       selectedFileDropDestination = nil
       availableFileDropDestinations = []
       if changed, acceptsUserInteraction { refreshPresentation() }
   }

   func accept(_ pasteboard: NSPasteboard) -> Bool {
       let targetDestination = choosingFileDropDestination ? selectedFileDropDestination : nil
       defer { endFileDrop() }
       guard canAcceptFileDrop(pasteboard) else { return false }

       let accepted: Bool
       var sentToBlip = false
       switch targetDestination {
       case .optimizeMedia:
           accepted = NotchFileToolsService.shared.openMediaDrop(pasteboard)
       case .blip(let target):
           sentToBlip = true
           accepted = BlipDropService.shared.send(pasteboard: pasteboard, to: target)
           if !accepted {
               let text = FeatureStrings.notchFiles(L10n.shared.language)
               _ = show(NotchNotice(event: .error,
                                    title: text.blipSectionTitle,
                                    detail: text.blipNotInstalled,
                                    symbol: "exclamationmark.triangle.fill"))
           }
       case .shelf, .none:
           accepted = ShelfService.shared.acceptDrop(pasteboard: pasteboard)
       }

       if accepted {
           heldDrag = false
           dragPlaceholder = false
           if targetDestination != .optimizeMedia {
               NotchFileToolsService.shared.hideMedia()
           }
           if sentToBlip, UserDefaults.standard.bool(forKey: DefaultsKey.shelfBlipCloseAfterSend) {
               collapse()
           } else {
               open(.files)
               reactMascot(.celebrate, patience: 30)
           }
       }
       return accepted
   }
   ```
   *(Note: verify `NotchEvent.error` or the appropriate `NotchEvent` case in `NotchService.swift` when wiring `NotchNotice` — if `NotchEvent` uses `.general` or `.system`, match the existing enum case.)*

---

### Task 7: `NotchFilesView.swift` & `ShelfSettings.swift`

1. **`Sources/Vorssaint/UI/Notch/NotchFilesView.swift`:**
   - Update `choosesDropDestination` (around line 21) so Blip targets work even when `AppFeature.mediaTools.isAvailable` is `false`:
     ```swift
     private var choosesDropDestination: Bool {
         service.choosingFileDropDestination
     }
     ```
   - Replace the two-card `HStack` inside `if choosesDropDestination { ... }` (lines 43–49) with `dropChooser`:
     ```swift
     @ViewBuilder
     private var dropChooser: some View {
         let destinations = service.availableFileDropDestinations
         let spacing = NotchFileToolsSupport.dropSpacing
         if destinations.count <= 3 {
             HStack(spacing: spacing) {
                 ForEach(destinations) { destination in
                     dropDestinationCard(for: destination)
                 }
             }
             .frame(maxWidth: .infinity, maxHeight: .infinity)
         } else {
             let columns = Int(ceil(Double(destinations.count) / 2.0))
             let firstRow = Array(destinations.prefix(columns))
             let secondRow = Array(destinations.dropFirst(columns))
             VStack(spacing: spacing) {
                 HStack(spacing: spacing) {
                     ForEach(firstRow) { destination in
                         dropDestinationCard(for: destination)
                     }
                 }
                 HStack(spacing: spacing) {
                     ForEach(secondRow) { destination in
                         dropDestinationCard(for: destination)
                     }
                 }
             }
             .frame(maxWidth: .infinity, maxHeight: .infinity)
         }
     }

     @ViewBuilder
     private func dropDestinationCard(for destination: NotchFileDropDestination) -> some View {
         let isSelected = service.selectedFileDropDestination == destination
             || (service.selectedFileDropDestination == nil && destination == .shelf)
         switch destination {
         case .shelf:
             dropDestination(FeatureStrings.notch(l10n.language).files,
                             symbol: "tray.and.arrow.down",
                             selected: isSelected)
         case .optimizeMedia:
             dropDestination(text.optimizeMedia,
                             symbol: "wand.and.stars",
                             selected: service.selectedFileDropDestination == .optimizeMedia,
                             available: archives.canAcceptMediaDrop)
         case .blip(let target):
             dropDestination(target.name,
                             symbol: target.symbolName,
                             selected: isSelected)
         }
     }
     ```

2. **`Sources/Vorssaint/UI/Settings/ShelfSettings.swift`:**
   - Add `@AppStorage` bindings at the top of `ShelfSettings`:
     ```swift
     @AppStorage(DefaultsKey.shelfBlipEnabled) private var blipEnabled = false
     @AppStorage(DefaultsKey.shelfBlipTargets) private var blipTargetsJSON = "[]"
     @AppStorage(DefaultsKey.shelfBlipAutoSend) private var blipAutoSend = true
     @AppStorage(DefaultsKey.shelfBlipCloseAfterSend) private var blipCloseAfterSend = false
     @State private var showingBlipEditor = false
     @State private var editingBlipTarget: BlipDeviceTarget?
     ```
   - Inside `if enabled { ... }` (after the `shelfBehaviorTitle` section), add `blipSection` gated by `if AppFeature.blip.isAvailable`:
     - Toggle for `text.blipEnable` + `text.blipEnableDescription` caption.
     - If `blipEnabled`:
       - Warning `Label(text.blipNotInstalled, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)` when `!BlipDropService.shared.isBlipInstalled`.
       - List of decoded `BlipDeviceTarget` rows with `Image(systemName: target.symbolName)`, `target.name`, optional `target.deviceIdentifier` caption, enable `Toggle`, edit button (`showingBlipEditor = true` with `editingBlipTarget = target`), and delete button (`minus.circle.fill`).
       - `"Add Device…"` button (`editingBlipTarget = nil; showingBlipEditor = true`).
       - `Toggle(text.blipAutoSend, isOn: $blipAutoSend)` + caption, plus Accessibility warning `Label(text.blipAccessibilityNeeded, systemImage: "hand.raised.fill").foregroundStyle(.orange)` when `blipAutoSend && !AXIsProcessTrusted()`.
       - `Toggle(text.blipCloseAfterSend, isOn: $blipCloseAfterSend)`.
   - Attach `.sheet(isPresented: $showingBlipEditor)` to present a compact form sheet (`BlipDeviceEditorSheet`) with:
     - `TextField(text.blipDeviceNamePlaceholder, text: $name)`
     - `TextField(text.blipDeviceIdentifierPlaceholder, text: $identifier)`
     - Icon `Picker` (`"paperplane.fill"`, `"desktopcomputer"`, `"laptopcomputer"`, `"iphone"`, `"ipad"`)
     - Cancel and Save buttons that encode the updated `[BlipDeviceTarget]` back to `blipTargetsJSON` via `BlipDropService.encodeTargets(...)`.

---

### Task 8: Unit Tests (`Tests/NotchFileToolsTests.swift`)

1. Call `blipTargetCodecContracts(suite)` and `multiDestinationDropGeometryContracts(suite)` inside `NotchFileToolsTests.run(_:)` right after `dropGeometryContracts(suite)`.
2. Add both test methods:
   ```swift
   private static func blipTargetCodecContracts(_ suite: TestSuite) {
       let target1 = BlipDeviceTarget(name: "Danny's Mac mini", deviceIdentifier: "Mac mini", symbolName: "desktopcomputer", isEnabled: true)
       let target2 = BlipDeviceTarget(name: "iPhone", deviceIdentifier: nil, symbolName: "iphone", isEnabled: false)
       let blank = BlipDeviceTarget(name: "   ", deviceIdentifier: nil, symbolName: "ipad", isEnabled: true)

       let json = BlipDropService.encodeTargets([target1, target2, blank])
       let decoded = BlipDropService.decodeTargets(from: json)
       suite.expect(decoded == [target1, target2, blank], "Blip target JSON codec round-trips cleanly")

       let enabled = BlipDropService.enabledTargets(from: json)
       suite.expect(enabled == [target1], "enabledTargets filters disabled and whitespace-only Blip targets")
       suite.expect(target1.effectiveMatchString == "Mac mini", "custom deviceIdentifier overrides display name")
       suite.expect(target2.effectiveMatchString == "iPhone", "effectiveMatchString falls back to trimmed name")
       suite.expect(BlipDropService.decodeTargets(from: "not-json").isEmpty, "malformed JSON returns empty target list")
   }

   private static func multiDestinationDropGeometryContracts(_ suite: TestSuite) {
       let geometry = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                    safeAreaTop: 32, cameraWidth: 180, layout: .spacious,
                                    customWidth: 500, customHeight: 400)
       let size = geometry.expandedSize(module: .files)
       let blip1 = BlipDeviceTarget(name: "Mac mini")
       let blip2 = BlipDeviceTarget(name: "iPhone")
       let blip3 = BlipDeviceTarget(name: "iPad")

       let three = NotchFileToolsSupport.dropDestinations(canOptimizeMedia: true, blipTargets: [blip1])
       let threeSlots = NotchFileToolsSupport.dropSlots(for: three, in: geometry, size: size)
       suite.expect(threeSlots.count == 3, "three destinations produce three slots")
       suite.expect(threeSlots.allSatisfy { $0.rect.minY == threeSlots[0].rect.minY }, "1-3 destinations sit on one horizontal row")
       suite.expect(!threeSlots[0].rect.intersects(threeSlots[1].rect) && !threeSlots[1].rect.intersects(threeSlots[2].rect),
                    "drop slots do not overlap")
       let centerOfBlip = CGPoint(x: threeSlots[2].rect.midX, y: threeSlots[2].rect.midY)
       suite.expect(NotchFileToolsSupport.dropDestination(at: centerOfBlip, slots: threeSlots) == .blip(blip1),
                    "dropDestination(at:slots:) resolves the targeted Blip slot")

       let four = NotchFileToolsSupport.dropDestinations(canOptimizeMedia: false, blipTargets: [blip1, blip2, blip3])
       let fourSlots = NotchFileToolsSupport.dropSlots(for: four, in: geometry, size: size)
       suite.expect(fourSlots.count == 4, "four destinations produce four slots")
       suite.expect(fourSlots[0].rect.minY == fourSlots[1].rect.minY && fourSlots[2].rect.minY > fourSlots[0].rect.maxY,
                    "4+ destinations wrap into a 2-row grid")
   }
   ```

---

## 5. Verification Commands & Manual QA

```bash
swift test --filter NotchFileToolsTests
./build.sh
```

**Manual QA Checklist:**
1. Open Settings → Shelf, enable **Shelf**, enable **Show Blip devices on the drop shelf**, and add 1–3 devices (e.g., `"Mac mini"`, `"iPhone"`).
2. Drag a non-media file (e.g., `.pdf`) toward the Dynamic Island → chooser shows **Shelf** + enabled **Blip** devices.
3. Drag an image or video toward the Dynamic Island → chooser shows **Shelf**, **Optimize media**, + enabled **Blip** devices.
4. Drag 4+ total destinations (e.g., Shelf + Optimize media + 2 Blip devices) → chooser wraps cleanly into a 2-row grid and hover selection highlights the exact card under the cursor.
5. Drop onto a Blip device → Blip's Share Extension opens with the dropped file(s); if Accessibility is granted and Auto-select is on, the matching device is selected.

---

## 6. Risk Mitigation & Codebase Gotchas

| Risk / Gotcha | Mitigation |
| --- | --- |
| Adding `case blip` to `AppFeature` breaks exhaustive switches | Task 2 explicitly lists all 4 switch sites (`FeatureCatalog.swift`, `FeatureVisibilitySupport.swift`, `FeatureHubSettings.swift`, `ReleaseChangeAliases.swift`). |
| `NotchFilesStrings` `Mirror` test fails on missing or `"—"` strings | Task 3 provides all 15 `AppLanguage` translations with zero em-dashes (`—`). |
| `SettingsBackupSupport` rejects `Data` defaults for `shelfBlipTargets` | `DefaultsKey.shelfBlipTargets` is stored as JSON `String` (`"[]"`). |
| Blip has no public CLI or local network protocol | Tier 1 uses `NSSharingService` (`net.blip.macos.share`) with `NSWorkspace.shared.open` fallback. |
| Promised files (Photos, Safari images) aren't on disk at drop time | `BlipDropService.send` materializes `NSFilePromiseReceiver` items into a scoped temp directory and cleans up via `NSSharingServiceDelegate`. |
| `NotchCanvas` uses flipped coordinates (`isFlipped == true`) | `NotchFileToolsSupport.dropSlots` computes `originY = geometry.pageTopInset` downward, matching `mediaDropArea(in:size:)` and SwiftUI `VStack`/`HStack`. |
