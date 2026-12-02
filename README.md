<div align="center">

<img src="assets/images/icon.png" alt="Kitsura Connect" width="88">

# Kitsura Connect

Клиент Mihomo на базе [FlClash](https://github.com/concord-net/FlClash), с компактным экраном подключения и офлайн-картой. Первая целевая платформа — Windows; сохранены проекты Android, macOS и Linux.

Старый Dashboard с карточками удалён. Главный экран и предпросмотр темы используют дизайн Kitsura с картой; значок приложения — синяя ASCII-кошка.

[Скачать Kitsura Connect для Windows](https://github.com/catoo-hub/kitsura-connect/releases/latest) · [Исходный код](https://github.com/catoo-hub/kitsura-connect)

- Импорт ссылки подписки Kitsura, Clash YAML, файлов и share-ссылок. User-Agent совместим с существующими правилами Clash Verge: `clash-verge/v0.1.3 kitsura-connect/v0.1.3 Platform/windows` (версия и платформа подставляются при запуске). Пользовательские адреса и ключи не встроены в приложение.
- Поддержка [HWID Remnawave](https://docs.rw/features/hwid-device-limit/#for-app-developers): при импорте и обновлении подписки отправляются `x-hwid`, `x-device-os` и `x-ver-os`. HWID — SHA-256 системного ID с отдельным namespace Kitsura; исходный ID не передаётся и не хранится в резервной копии. Ошибки лимита устройств показываются до сохранения профиля.
- Готовый YAML использует свои группы, правила и DNS. Группы с `hidden: true` скрыты на странице прокси, но доступны как вложенные варианты. Для списка share-ссылок без конфигурации создаётся только ручной селектор `Kitsura`.
- TLS Fragment — отдельный переключатель, выключенный по умолчанию. Первое TLS ClientHello на новом TCP-соединении делится внутри SNI; если разобрать SNI не удалось, применяется разбивка на три части. UDP/QUIC не затрагиваются. TCP-сегментация не гарантирует обход DPI с восстановлением потока; TLS-проверка сертификатов сохраняется.
- Ошибки содержат причину, следующий шаг и кнопку копирования диагностики. В отчёт входят последние 100 записей; адреса, ссылки, ключи, учётные данные и пути скрываются.
- Статистика берётся из ядра. Карта отмечает страну подтверждённого выходного IP, а не физическое местоположение устройства. Геометрия карты — Natural Earth, public domain; источник указан в `assets/data/connect_world.json`.

## TUN и защита соединения

В новых настройках TUN включён по умолчанию. Сохранённое значение старой установки не меняется: его можно включить в быстрых настройках или разделе «Сеть».

В Windows переключатель «Блокировать интернет при сбое VPN» работает отдельно от TUN. Для игр или других задач блокировку можно выключить, оставив VPN включённым. Защита сохраняет группы, правила и DNS профиля; собственные Smart/GLOBAL не создаются. Заданные в конфиге направления «Без VPN» используют прямое подключение. Для работы фильтров требуются включённый TUN, автоматические маршруты и имя интерфейса KitsuraConnect.

Защита требует установленной службы Kitsura Connect и TUN. При аварии ядра или службы фильтры Windows сохраняют блокировку IPv4/IPv6. «Отключить», явный выход из приложения и «Разблокировать интернет» снимают её; обычное сворачивание — нет. Обновление сохраняет действующую блокировку, удаление приложения убирает его фильтры. Перезапуск Windows или службы BFE сбрасывает временные фильтры. Защита не предназначена для противодействия программам с правами администратора.

При выключенном VPN главный экран не делает автоматический запрос через обычное соединение. `DIRECT` помечается «Без VPN»; ошибка TUN не переключает клиент незаметно на системный прокси.

Логика блокировки проверяется тестами без изменения сети хоста. Реальное поведение WFP, потери TUN и восстановления после аварии требует отдельной проверки на Windows.

Ядро включает Mihomo Alpha `faf5a5e0a2d72a31bac4de4f50e4f2250312fd23` и необходимые интеграционные API FlClash. Патчи, их ограничения и порядок применения описаны в [core/patches/README.md](core/patches/README.md).

## Сборка

Требуются Flutter 3.50.1, Go 1.27.x и Rust через rustup. Для Windows нужны Visual Studio Build Tools с C++ и Windows SDK; Inno Setup 6 нужен только для установщика. Flutter требует поддержки символьных ссылок. Не обновляйте зависимости без необходимости: версии зафиксированы в lock-файлах.

```sh
git submodule update --init --recursive
dart tool/apply_core_patches.dart
flutter pub get
dart run build_runner build
flutter gen-l10n
flutter analyze --no-fatal-infos
flutter build windows --release
```

Готовый Windows-клиент находится в `build/windows/x64/runner/Release/KitsuraConnect.exe`; распространять нужно всю папку `Release`, включая ядро, DLL и `data`. Для упаковки установщика и portable ZIP: `dart tool/package.dart windows --targets exe,zip --tag v0.1.3 --env stable`. `INNO_SETUP_PATH` может указывать на папку Inno Setup 6.7.4.

Ручной workflow `Windows release` собирает существующий тег, проверяет SHA-256 артефактов и сохраняет их в Actions. Публикация в Releases включается отдельным параметром `publish`.

Для разработки и просмотра интерфейса без изменения системного прокси, DNS или TUN:

```sh
flutter run -d windows --dart-define=SAFE_MODE=true
```

У клиента отдельные идентификаторы приложения, данные, служба и схема `kitsura://install-config?url=...`. Он не регистрирует общие схемы `clash://` и `flclash://`; их можно вставлять при импорте. Настоящее подключение, разрешения TUN и поведение конкретного провайдера проверяются обычной сборкой вручную.

## Установка и обновления

В Windows используйте `KitsuraConnect-0.1.3-windows-amd64-setup.exe`: компактный тёмный установщик без системной рамки позволяет выбрать папку и ярлык. Для установки службы требуются права администратора. Установщик пока не имеет цифровой подписи.

Начиная с 0.1.1 клиент проверяет новые версии в публичных [GitHub Releases Kitsura Connect](https://github.com/catoo-hub/kitsura-connect/releases). При наличии версии предлагает скачать обновление, проверяет SHA-256 и запускает установку после подтверждения. Проверку можно отключить в настройках. В portable-версии открывается страница релиза для ручного обновления.

В локальной версии 0.1.0 проверка обновлений была отключена: для перехода на этот канал один раз установите новую версию вручную. Portable и установленный клиент используют одну папку данных Kitsura Connect в профиле Windows; перед переходом можно экспортировать резервную копию через настройки.

## HWID в версии 0.1.1

Windows использует MachineGuid, Android — ANDROID_ID, macOS — IOPlatformUUID, Linux — machine-id. Обновление приложения сохраняет HWID; переустановка ОС, сброс устройства или смена Android-ключа подписи могут изменить его. Если системный ID недоступен, клиент сообщает об ошибке и не создаёт случайное новое устройство.

HWID отправляется только при загрузке подписки по HTTPS, не при скачивании скриптов, иконок и обновлений. HTTP-ссылки отклоняются до чтения ID. Перенаправление внутри одного origin сохраняет HWID; при смене origin заголовки устройства и авторизации удаляются. Переход с HTTPS на HTTP запрещён. Если сервер после перенаправления требует HWID, добавьте его конечную HTTPS-ссылку напрямую. Копируемая диагностика скрывает HWID.

## Проверки

Для 0.1.3 проходят 395 целевых Flutter-проверок и `flutter analyze`. Полный Flutter-прогон: 5357 успешных, 13 пропусков и 35 ошибок; повтор проблемных файлов дал 81 успешную проверку, два пропуска и 34 прежних платформенных/CRLF-ошибки. Нестабильный тест локального приёма ссылки прошёл при повторе; один ранее зависавший тест редактора исключён. Полный Go-прогон: 328 успешных, один пропуск и два прежних сбоя Windows-фикстур; девять целевых проверок сохранения конфигурации и `go vet` проходят. Полный набор не считается проходящим.

Для 0.1.2 проходят 402 целевые Flutter-проверки, 55 тестов Helper и `flutter analyze`. Полный Go-прогон: 339 успешных, один пропуск и два известных сбоя Windows-фикстур; `go vet` проходит. Полный Flutter-прогон: 5334 успешных, 13 пропусков и 45 ошибок; повтор проблемных файлов отдельно дал 38 ошибок. Четыре из них в затронутых тестах исправлены и включены в успешные целевые прогоны, остальные относятся к существующим платформенным/CRLF-фикстурам. Один ранее зависавший тест редактора исключён. Полный набор не считается проходящим.

Предыдущие проверки 0.1.1:

- Собраны Windows x64 Debug с `SAFE_MODE=true` и Release portable ZIP; окно проверено в Windows. В ZIP присутствуют ядро, служба, DLL, ресурсы и карта; SHA-256 совпадает с `dist/manifest.json`.
- `flutter pub get` и `flutter analyze --no-fatal-infos` проходят. Проверки изменённых функций: 329 тестов проходят, два теста отключённого upstream-обновления пропущены; ещё 36 проверок интерфейса, выбора группы и готовности подключения проходят.
- Проходят 43 теста службы Windows, 46 тестов сборочных инструментов, тесты фрагментации и настоящий локальный TLS handshake с проверкой сертификата.
- Подписка проверена HTTPS-запросом с User-Agent клиента: сервер отдаёт Clash YAML и заголовок учёта трафика. Адрес и содержимое подписки в исходники и сборку не добавлены.
- Для 0.1.1 проходят 144 проверки HWID, подписок и диагностики, а после включения собственного канала — 124 проверки обновлений, подписок и идентификации. Чтение HWID проверено на Windows без вывода системного ID и без регистрации устройства на сервере.
- Полный Flutter-прогон после добавления HWID, до удаления Dashboard, с исключённым зависающим тестом редактора завершился: 5478 успешных проверок, 15 пропусков и 50 ошибок. Ошибки связаны с Windows-фикстурами путей, CRLF, Linux/macOS и native mocks; полный набор не считается проходящим. Полный Go-набор имеет два сбоя Windows-фикстур, воспроизведённых также на исходном FlClash.
- Финальная проверка инструментов упаковки: 130 успешных проверок, четыре пропуска и два известных сбоя CRLF-фикстур сайта. Проверки упаковки, канала выпусков и ресурсов иконки проходят; реальная сборка GitHub Actions ещё не запускалась.
- После удаления Dashboard проходят 133 проверки главного экрана, навигации и темы. Светлый и тёмный предпросмотр с обычной и плавающей навигацией проверены по изображениям; три экрана установщика проверены в изолированном макете без установки на хосте.

Android, macOS и Linux ещё не собраны. Реальный VPN-сеанс, разрешения TUN, обход DPI провайдера и установка обновления поверх работающего клиента не проверялись. Превью в `dist/kitsura-preview-*-test-data.png` используют тестовые данные.

Лицензия GPL-3.0 и исходные уведомления FlClash/Mihomo сохранены. Ниже — исходная документация FlClash; ссылки на пакеты и сервисы в ней относятся к upstream-проекту.

---

# FlClash

A multi-platform proxy client based on ClashMeta. Simple to use, open source and ad-free.

**English** · [简体中文](README_zh_CN.md)

[![Release](https://img.shields.io/github/v/release/chen08209/FlClash?style=flat-square&label=release)](https://github.com/chen08209/FlClash/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/chen08209/FlClash/total?style=flat-square&logo=github)](https://github.com/chen08209/FlClash/releases)
[![License](https://img.shields.io/github/license/chen08209/FlClash?style=flat-square)](LICENSE)
[![Telegram](https://img.shields.io/badge/Telegram-channel-26A5E4?style=flat-square&logo=telegram&logoColor=white)](https://t.me/FlClash)

[Website](https://chen08209.github.io/FlClash) · [Download](#download) · [Changelog](CHANGELOG.md) · [Build from source](#build-from-source)

</div>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="snapshots/preview-dark.png">
    <img alt="FlClash dashboard on a MacBook and a phone" src="snapshots/preview.png" width="92%">
  </picture>
</p>

## Features

- **One app for Android, Windows, macOS and Linux**, with x64 and ARM64 builds on the desktop.
- **mihomo (Clash.Meta) core** with rule routing, proxy groups, latency tests, system proxy and TUN mode.
- **Profiles** from a subscription link or a file, with a built-in editor, override scripts, and custom rules,
  proxies and proxy groups.
- **Live views** of connections, requests, DNS queries and logs.
- **Material You design with Apple-style interaction**: dynamic color, light and dark themes, continuous corners,
  sheets that snap between heights, and layouts that adapt from phones to desktops.
- **Backup and restore** through WebDAV or a local file.
- **Platform touches**: a Quick Settings tile, per-app proxy and Android TV support on Android; a tray menu and
  global hotkeys on the desktop.
- **Open source and ad-free**, licensed under GPL-3.0.

## Download

Get the latest build from [GitHub Releases](https://github.com/chen08209/FlClash/releases/latest), or open the
[website](https://chen08209.github.io/FlClash#download), which picks the right file for your device.

| Platform | Packages | Notes |
| --- | --- | --- |
| Android | APK for `arm64` (arm64-v8a), `armv7` (armeabi-v7a) and `amd64` (x86_64) | Most phones use `arm64`. Also on the F-Droid repository below. |
| Windows 10 and later | Installer (`.exe`) or portable `.zip`, for x64 and ARM64 | Pick ARM64 on Snapdragon and other ARM laptops. |
| macOS 12 and later | DMG for Apple Silicon and Intel | Also on Homebrew. |
| Linux | `.deb`, `.rpm` and AppImage, for x64 and ARM64 | See the tray note below. |

<p>
  <a href="https://chen08209.github.io/FlClash-fdroid-repo/repo?fingerprint=789D6D32668712EF7672F9E58DEEB15FBD6DCEEC5AE7A4371EA72F2AAE8A12FD"><img alt="Get it on F-Droid" src="snapshots/get-it-on-fdroid.svg" height="56"></a>
  <a href="https://github.com/chen08209/FlClash/releases/latest"><img alt="Get it on GitHub" src="snapshots/get-it-on-github.svg" height="56"></a>
</p>

**Homebrew**

```bash
brew tap chen08209/tap
brew install --cask flclash
```

**macOS first launch**

The app is not notarized, so macOS refuses to open it the first time. After dragging it to Applications, run
`xattr -dr com.apple.quarantine /Applications/FlClash*.app`, or choose Open Anyway under System Settings > Privacy &
Security. Later updates install from inside the app.

**Linux tray icon**

The tray icon is a StatusNotifierItem. KDE Plasma, XFCE and most panels show it as is; GNOME needs the
AppIndicator and KStatusNotifierItem Support extension.

**Unattended desktop**

FlClash starts the core only after the disclaimer is accepted. Where nobody can click it, such as a container, set
`FLCLASH_ACCEPT_DISCLAIMER=1` in the app's environment to accept it on first launch.

## Usage

**Import a profile from a link.** Opening a link in this form imports the subscription into FlClash. The `clashmeta://`
and `flclash://` schemes work the same way.

```text
clash://install-config?url=<URL-encoded subscription link>
```

**Automate on Android.** Tasker, MacroDroid and similar apps can start, stop or toggle the proxy by starting an
activity with one of these actions:

```text
com.follow.clash.action.START
com.follow.clash.action.STOP
com.follow.clash.action.TOGGLE
```

From a computer, the same works over adb:

```bash
adb shell am start -a com.follow.clash.action.TOGGLE
```

## Build from source

You need [Flutter](https://docs.flutter.dev/get-started/install) 3.50 (release builds use 3.50.1),
[Go](https://go.dev/dl/) 1.27 and [Rust](https://rustup.rs/) installed through rustup. Each platform builds on its own
host, except Android, which builds anywhere.

```bash
git clone --recursive https://github.com/chen08209/FlClash.git
cd FlClash
flutter pub get
dart run tool/package.dart android   # or windows, macos, linux
```

Packages land in `dist/`. The Go core and the Rust libraries are compiled as part of the Flutter build.

| Platform | Also needed |
| --- | --- |
| Android | Android SDK with the NDK. Add `--arch arm64` to build a single ABI. |
| Windows | GCC (MinGW-w64) for the core and [Inno Setup](https://jrsoftware.org/isinfo.php) 6 for the installer. |
| macOS | Xcode and Node.js. The script installs `appdmg` through npm. |
| Linux | Debian or Ubuntu. The script installs the build packages with apt and downloads `appimagetool`. |

Run `dart run tool/package.dart --help` for the remaining options, such as `--targets` to build only some package formats or `--dry-run` to list the files a run would write.

## Support

Starring the repository is the easiest way to support the project. Questions and announcements go to the
[Telegram channel](https://t.me/FlClash); bugs and feature requests go to
[GitHub Issues](https://github.com/chen08209/FlClash/issues).

<a href="https://star-history.com/#chen08209/FlClash&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=chen08209/FlClash&type=Date&theme=dark">
    <img alt="Star history" src="https://api.star-history.com/svg?repos=chen08209/FlClash&type=Date" width="640">
  </picture>
</a>

## License

FlClash is released under the [GPL-3.0 license](LICENSE).
