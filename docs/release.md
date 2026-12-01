# Выпуск

Сборку для других людей подписывает сертификат Apple «Developer ID Application», затем её проверяет Apple (нотаризация). После этого macOS открывает Пульт без предупреждений. Подпись и проверка идут на Mac владельца: сертификат не покидает его связку ключей, а в GitHub не хранятся никакие секреты.

## Один раз

1. Участие в [Apple Developer Program](https://developer.apple.com/programs/enroll/) на имя владельца репозитория.
2. Сертификат «Developer ID Application» в связке ключей этого Mac: [developer.apple.com → Certificates → +](https://developer.apple.com/account/resources/certificates/add), тип Developer ID Application, файл запроса — из «Связки ключей» («Ассистент сертификации» → «Запросить сертификат у бюро сертификации» → «Сохранить на диске»). Скачанный сертификат открыть двойным щелчком.
3. Пароль приложения на [account.apple.com](https://account.apple.com) → «Вход и безопасность» → «Пароли приложений», затем один раз в Терминале:

   ```bash
   xcrun notarytool store-credentials pult-notary --apple-id <Apple ID> --team-id <Team ID>
   ```

   Команда спросит пароль приложения и сохранит его в связке ключей. Team ID — на [developer.apple.com/account](https://developer.apple.com/account) в разделе Membership.

## Каждый выпуск

1. Поднять `CFBundleShortVersionString` и `CFBundleVersion` в `Resources/Info.plist`, закоммитить.
2. `scripts/release.sh` — сборка, подпись, проверка Apple, архив `build/release/Pult-<версия>.zip`.
3. `gh release create v<версия> build/release/Pult-<версия>.zip --title "Пульт <версия>" --notes-file <заметки>`.

`scripts/release.sh --dry-run` собирает то же своей подписью и без проверки Apple, чтобы убедиться, что в сборку не попало лишнее.

## Осознанные ограничения

- Сборка только для Apple Silicon.
- Обновлений внутри приложения нет: новая версия скачивается со страницы Releases.
- Личный словарь сокращений `local/layout-seed.txt` в выпуск не попадает. Сценарий выпуска останавливается, если в сборке есть любой файл, кроме программы, `Info.plist` и подписи.
- Идентификатор `local.pult` не меняется: от него зависит папка песочницы, и смена стёрла бы у текущих пользователей историю и настройки.
