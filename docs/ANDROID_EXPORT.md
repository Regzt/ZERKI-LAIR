# Экспорт проекта под Android

## Готовый файл

Собранный APK лежит здесь:

```
android/zerki-town-release.apk
```

Параметры пакета: `com.zerkitown.game`, версия `1.2` (versionCode 3), минимальный Android 7.0 (API 24),
подписан debug-ключом (для теста на телефоне и раздачи друзьям — годится; для Google Play — нет, см. ниже).

---

## Что уже установлено на этом компьютере

| Что | Где |
|---|---|
| Godot 4.8 + шаблоны экспорта | `D:\SteamLibrary\steamapps\common\Godot Engine\` |
| JDK 17 (нужен Godot для подписи) | `D:\Android\jdk17` |
| Android SDK (platform-tools + build-tools) | `%LOCALAPPDATA%\Android\Sdk` (скрипт также проверяет `D:\Android\Sdk`) |
| Debug-ключ подписи | `D:\SteamLibrary\steamapps\common\Godot Engine\editor_data\keystores\debug.keystore` |
| Скрипт сборки | `tools\export_android.ps1` |
| Кнопка-обёртка для двойного клика | `tools\build_android.bat` |

В настройках редактора Godot (`Редактор → Настройки редактора → Экспорт → Android`) уже прописаны
пути к JDK и Android SDK. Если когда-нибудь перенесёшь эти папки — обнови пути там же,
либо просто поправь переменные в начале `tools\export_android.ps1`.

---

## Способ 1: сборка скриптом (самый быстрый)

Двойной клик по **`tools\build_android.bat`** — соберётся `android\zerki-town-release.apk`.

Или из терминала в папке проекта:

```powershell
# обычная (release) сборка
powershell -ExecutionPolicy Bypass -File tools\export_android.ps1

# debug-сборка (с отладочной информацией, для тестов)
powershell -ExecutionPolicy Bypass -File tools\export_android.ps1 -Debug

# собрать и сразу поставить на телефон, подключённый по USB (включена отладка по USB)
powershell -ExecutionPolicy Bypass -File tools\export_android.ps1 -Install
```

Скрипт сам:
1. создаёт debug-ключ, если его нет;
2. прописывает пути к JDK/SDK в настройки Godot;
3. запускает экспорт и проверяет, что APK реально создан и подписан.

Сборка занимает 1–3 минуты. Готовый файл: `android\zerki-town-release.apk`
(в git папка `android/` не попадает — она в `.gitignore`).

---

## Способ 2: сборка руками в редакторе Godot

1. Открыть проект в Godot 4.8.
2. Меню **Проект → Экспорт…** (Project → Export).
3. Выбрать пресет **Android** (он уже настроен: пакет, версия, иконки, arm64).
4. Проверить, что внизу нет красных ошибок. Если пишет про Java SDK / Android SDK —
   открыть **Редактор → Настройки редактора → Экспорт → Android** и указать:
   - `Java SDK Path` → `D:/Android/jdk17`
   - `Android SDK Path` → `C:/Users/<user>/AppData/Local/Android/Sdk` (или `D:/Android/Sdk`, если он там)
5. Нажать **Экспорт проекта…** (Export Project…), выбрать путь `android/zerki-town-release.apk`.
6. Снять галочку **«Экспорт с отладкой»** (Export With Debug), если нужна release-версия.

Если Godot ругается, что не хватает **export templates** — их ставит
**Редактор → Управление шаблонами экспорта** (скачать версию 4.8).

---

## Как поставить APK на телефон

**Вариант А — по USB:**
1. На телефоне включить «Для разработчиков» → «Отладка по USB».
2. Подключить кабель, разрешить отладку на экране телефона.
3. Запустить сборку с флагом `-Install` (см. выше) или вручную:
   ```powershell
   %LOCALAPPDATA%\Android\Sdk\platform-tools\adb.exe install -r android\zerki-town-release.apk
   ```

**Вариант Б — без кабеля:** скинуть APK на телефон (Telegram «Избранное», облако, кабель),
открыть файл в проводнике телефона и разрешить установку из этого источника.

> Если APK не ставится поверх старой версии с ошибкой `INSTALL_FAILED_UPDATE_INCOMPATIBLE` —
> старая версия подписана другим ключом. Удали старое приложение и поставь заново.

---

## Публикация в Google Play (свой ключ)

Google Play **не принимает** APK, подписанные debug-ключом. Нужен свой ключ, и его нельзя терять:
без него нельзя выпускать обновления существующего приложения.

### 1. Создать ключ (один раз)

```powershell
D:\Android\jdk17\bin\keytool.exe -genkeypair -v -keystore D:\Android\keys\release.keystore `
  -alias zerki -keyalg RSA -keysize 2048 -validity 10000 `
  -dname "CN=ZERKI, O=ZERKI, C=RU"
```

`keytool` спросит пароль — придумай надёжный и **сохрани его** вместе с файлом `.keystore`
(сделай резервную копию в надёжном месте).

### 2. Прописать ключ в скрипте

В `tools\export_android.ps1` в блоке «Ключ для публикации»:

```powershell
$PlayKeystore     = "D:\Android\keys\release.keystore"
$PlayKeystoreUser = "zerki"
$PlayKeystorePass = "твой-пароль"
```

### 3. Собирать релиз с этим ключом

```powershell
powershell -ExecutionPolicy Bypass -File tools\export_android.ps1 -PlayKey
```

### 4. Перед каждым обновлением в Play

В `export_presets.cfg` (или в окне экспорта, вкладка «Android») увеличивать:

- `version/code` (`versionCode`) — целое число, **строго больше** предыдущего;
- `version/name` (`versionName`) — версия для людей, например `1.3`.

Формат загрузки: Play сейчас принимает **AAB**. Для него в пресете нужно включить
`gradle_build/use_gradle_build=true` и выбрать формат AAB — это уже требует установленного
Gradle-шаблона (`android/build` в проекте). Для тестов и раздачи APK достаточно того, что есть.

---

## Частые ошибки

| Сообщение | Что делать |
|---|---|
| `Требуется указать верный путь к Java SDK` | Прописать `D:/Android/jdk17` в настройках редактора (Экспорт → Android). JDK 8/11 не подойдёт, нужен 17. |
| `Неверный путь к Android SDK... каталог «build-tools» отсутствует` | Прописать `%LOCALAPPDATA%/Android/Sdk` (или `D:/Android/Sdk`) в настройках редактора. Если папки нет — переустановить компоненты: `%LOCALAPPDATA%\Android\Sdk\cmdline-tools\latest\bin\sdkmanager.bat "platform-tools" "build-tools;36.0.0"` |
| `Не удалось найти хранилище ключей релиза` | Не найден файл ключа из пресета. Скрипт решает это сам через переменные `GODOT_ANDROID_KEYSTORE_RELEASE_*`. В редакторе — указать существующий `.keystore` в окне экспорта. |
| `Unable to open Android 'build-tools' directory` | То же: неверный путь к Android SDK. |
| APK собрался, но не ставится | Удалить старую версию приложения (другой ключ подписи) или проверить, что телефон на Android 7+. |
| Экспорт падает на кириллице в пути | Папка проекта содержит кириллицу — Godot это переживает, но внешние утилиты иногда нет. Скрипт уже обходит проблему, запуская Godot с рабочей папкой проекта. |

---

## Короткая шпаргалка

```powershell
# обычная сборка
tools\build_android.bat

# или
powershell -ExecutionPolicy Bypass -File tools\export_android.ps1

# поставить на телефон
powershell -ExecutionPolicy Bypass -File tools\export_android.ps1 -Install

# релиз в Google Play своим ключом
powershell -ExecutionPolicy Bypass -File tools\export_android.ps1 -PlayKey
```

Результат всегда: `android\zerki-town-release.apk` (или `-debug.apk` для `-Debug`).
