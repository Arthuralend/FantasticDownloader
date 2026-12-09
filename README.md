# Fantastic Downloader

Приложение для **macOS** и **iOS/iPadOS**, которое скачивает видео (и аудио) по ссылке с YouTube, Instagram, Facebook, TikTok, X/Twitter, Vimeo, Reddit, SoundCloud и сотен других сайтов.

Дизайн — футуристичный «космос»: в центре экрана анимированная чёрная дыра (горизонт событий, фотонное кольцо, аккреционный диск из частиц). Вставляете ссылку — она «поглощается»: проходит ударная волна, диск ускоряется, вокруг горизонта растёт неоновое кольцо прогресса.

## Возможности

- Вставка ссылки кнопкой «Вставить» (без системного запроса доступа к буферу) или вручную; в одном тексте можно найти сразу несколько ссылок.
- **macOS:** ссылку можно перетащить прямо в чёрную дыру.
- Режимы **Видео / Аудио**, качество от 360p до «Максимум».
- Очередь с параллельными загрузками, прогресс, отмена, повтор.
- Карусели Instagram и посты с несколькими медиа скачиваются целиком.
- **iOS:** сохранение в «Фото» и в «Файлы» (папка приложения), «Поделиться», предпросмотр через Quick Look.
- **macOS:** файлы сохраняются в `~/Downloads/Fantastic Downloader`, кнопка «Показать в Finder».
- История загрузок сохраняется между запусками.
- Deep link `fantastic://download?url=<ссылка>` — удобно для Команд (Shortcuts) и меню «Поделиться» на iOS.

## Как это работает

| | Движок | Что нужно |
|---|---|---|
| **macOS** | [yt-dlp](https://github.com/yt-dlp/yt-dlp) — запускается локально, 1000+ сайтов | Ничего: при первом запуске приложение само скачает yt-dlp, ffmpeg (склейка видео и звука) и deno (нужен yt-dlp для YouTube). Если у вас они уже стоят через Homebrew, будут использованы они |
| **iOS** | [cobalt](https://github.com/imputnet/cobalt) API — открытый сервер загрузок | Адрес вашего сервера cobalt в настройках |

iOS не разрешает приложениям запускать загрузчики вроде yt-dlp, поэтому на iPhone ссылку обрабатывает сервер, а приложение скачивает уже готовый файл. На Mac можно использовать оба движка.

### Свой сервер для iOS (5 минут)

На Mac или любом компьютере с Docker:

1. Откройте `server/docker-compose.yml` и пропишите в `API_URL` IP-адрес компьютера в локальной сети.
2. Запустите:

   ```bash
   cd server && docker compose up -d
   ```

3. В приложении на iPhone: Настройки → «Адрес API» → `http://<IP>:9000` → «Проверить соединение».

Чтобы приложение работало и вне дома, разверните тот же контейнер на VPS с доменом и HTTPS. Публичный `api.cobalt.tools` для сторонних приложений закрыт, поэтому нужен свой инстанс.

> Некоторые сайты (особенно YouTube и Instagram) периодически блокируют серверные загрузки. На macOS при проблемах с Instagram/Facebook включите в настройках «Cookies из браузера», где вы залогинены.

## Сборка

Нужен Mac с Xcode 15+ (iOS 17+, macOS 14+).

```bash
./scripts/bootstrap.sh
```

Скрипт поставит [XcodeGen](https://github.com/yonaskolb/XcodeGen) (если его нет), сгенерирует `FantasticDownloader.xcodeproj` и откроет его. Дальше:

1. Выберите схему `FantasticDownloader-macOS` или `FantasticDownloader-iOS`.
2. В Signing & Capabilities укажите свою команду (Team) — для iPhone хватит бесплатного Apple ID.
3. ⌘R.

macOS-версия собирается без App Sandbox: ей нужно запускать yt-dlp и ffmpeg. Это приложение для распространения напрямую (или для себя), а не через Mac App Store. iOS-версию можно поставить на свой iPhone из Xcode, через TestFlight или AltStore; App Store обычно не пропускает загрузчики с YouTube.

## Структура

```
project.yml                 — описание проекта для XcodeGen (2 таргета: iOS и macOS)
Shared/
  App/                      — точка входа
  Models/                   — DownloadItem, SourcePlatform, AppSettings
  Services/
    DownloadManager.swift   — очередь, параллельность, история
    CobaltEngine.swift      — движок через cobalt API (iOS + macOS)
    YtDlpEngine.swift       — локальный движок yt-dlp (macOS)
    YtDlpManager.swift      — поиск / установка / обновление yt-dlp
    FileDownloader.swift    — загрузка файлов с прогрессом и отменой
    PhotoSaver.swift        — сохранение в медиатеку (iOS)
  Views/
    SingularityView.swift   — анимированная чёрная дыра (Canvas + TimelineView)
    StarfieldView.swift     — звёздный фон
    ContentView.swift, LinkInputView.swift, DownloadRow.swift, SettingsView.swift
  Theme/Theme.swift         — палитра, стекло, неоновые кнопки
  Resources/Assets.xcassets — иконка и цвета
iOS/, macOS/                — Info.plist и entitlements
server/docker-compose.yml   — сервер cobalt для iOS
```

## Юридическое

Скачивайте только тот контент, на который у вас есть права (свои видео, видео со свободной лицензией, разрешение автора), и соблюдайте правила площадок.
