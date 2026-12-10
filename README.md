# ZERKI-LAIR (zerki town)

Небольшой 2D-мир с персонажем, чатом, омутом, РПГ-миниигрой и слот-машиной.
Движок — **Godot 4.7**, рендер — **GL Compatibility**, целевые платформы — Windows и Android.

## Быстрый старт

1. Открыть `project.godot` в Godot 4.7.
2. Нажать **F5** (главная сцена — `scenes/World.tscn`).
3. Для запуска конкретной сцены открыть её и нажать **F6**.

## Управление

| Действие | Клавиатура / мышь |
| --- | --- |
| Движение | WASD / стрелки |
| Взаимодействие | E |
| Чат | Enter |
| Настройки | Esc |
| Приближение | колесо мыши |

На телефоне появляются сенсорный джойстик и кнопки. Раскладка кнопок
настраивается в меню настроек; `Dash`, `Fire` и `Parry` доступны только
в РПГ-миниигре.

## Структура проекта

```
scenes/        сцены и игровые скрипты
autoload/      глобальные сервисы (настройки, сеть, сенсорное управление, звук затвора)
assets/        графика, звуки, музыка, шрифты
shaders/       шейдеры (вода, пост-обработка)
data/          данные персонажа (character_parts.json)
tools/         отладочные сцены и пробники
docs/          документация и исходники
android/       собранные APK (игнорируется git)
build/windows/ готовая Windows-сборка и LAN-хелперы (игнорируется git)
addons/        редакторный плагин godot_mcp
```

Конфигурация деталей персонажа загружается из `res://data/character_parts.json`.
Если игрок меняет детали в редакторе персонажа на телефоне, изменения
сохраняются в `user://character_parts.json` (в редакторе — обратно в проект).

## Сборка

### Android (debug)

```powershell
$env:JAVA_HOME = 'D:\Android\jdk17'
& 'D:\SteamLibrary\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe' `
  --headless --path . --export-debug "Android" "android/zerki-town-debug.apk"
```

### Android (release)

Дополнительно задать переменные окружения для keystore:

```powershell
$env:GODOT_ANDROID_KEYSTORE_RELEASE_PATH = 'путь\к\keystore.jks'
$env:GODOT_ANDROID_KEYSTORE_RELEASE_USER = 'androiddebugkey'
$env:GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD = 'android'
```

и заменить `--export-debug` на `--export-release`.

### Windows

Экспорт из редактора: **Проект → Экспорт → Windows Desktop**.
Готовая сборка и LAN-хелперы лежат в `build/windows/`:

- `zerki town32.exe` + `zerki town32.pck` — игра;
- `LAN_FIREWALL_FIX.bat` — разрешает порты 8910/UDP и 8912/UDP в брандмауэре;
- `LAN_README.txt` — инструкция по локальной сети.

## Звук затвора

Скриншоты игра не сохраняет. Когда игрок снимает кадр (Print Screen или
копирование снимка в буфер обмена через Win+Shift+S / «Ножницы»), играет
звук затвора; в сетевой игре его слышат все участники.

На Android системный скриншот не перехватывается (ОС не сообщает о нём
приложению), поэтому звук затвора работает на ПК.

## Полезные заметки

- Омут (`scenes/BirthPool.tscn`) — отдельная сцена. В `World.tscn` его можно
  свободно двигать; проходима только зелёная вода, основания клыков — солидны.
- Для правильной сортировки верхнего оверлея омута `BirthPool.gd` переносит
  `PoolTop` в родителя сцены: y-sort в Godot работает только среди прямых
  детей одного родителя.
- Плагин `addons/godot_mcp` нужен только для отладки из редактора и не влияет
  на геймплей.
