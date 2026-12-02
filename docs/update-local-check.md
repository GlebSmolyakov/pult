# Локальная проверка обновления

Этот прогон выполняет владелец вне песочницы инструмента. Закройте установленный Пульт перед запуском тестовой копии: обе используют идентификатор local.pult. Контейнер и связку ключей не удаляйте. Прогон проверяет загрузку помощника через LaunchServices, отсутствие окон Sparkle и переход между бандлами; PultChecks этого не заменяет.

В корне рабочего дерева подготовьте ключи и обе сборки. Настоящий публичный ключ в Resources не изменяется. Каталог local игнорируется git. При повторении используйте свежий каталог или сохраните прежние одноразовые ключи.

```bash
export PATH="/Library/Developer/CommandLineTools/usr/bin:$PATH"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/module-cache"
mkdir -p local/update-live/www local/update-live/A local/update-live/B
swift -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX.sdk -target arm64-apple-macosx15.0 scripts/update-crypto.swift generate-test-key local/update-live/key
export PULT_SPARKLE_PUBLIC_KEY_FILE="$PWD/local/update-live/key/public-key.txt"
export PULT_FEED_URL="http://127.0.0.1:8765/appcast.xml"
export PULT_SIGN_IDENTITY="Pult Local Signing"
PULT_APP="$PWD/local/update-live/A/Pult.app" PULT_WITH_SEED=0 scripts/build.sh
PULT_APP="$PWD/local/update-live/B/Pult.app" PULT_WITH_SEED=0 scripts/build.sh
/usr/libexec/PlistBuddy -c 'Set :CFBundleVersion 4' local/update-live/B/Pult.app/Contents/Info.plist
/usr/libexec/PlistBuddy -c 'Set :CFBundleShortVersionString 0.3.1' local/update-live/B/Pult.app/Contents/Info.plist
codesign --force --options runtime --entitlements Resources/Pult.entitlements --sign "$PULT_SIGN_IDENTITY" local/update-live/B/Pult.app
codesign --verify --deep --strict local/update-live/B/Pult.app
ditto -c -k --norsrc --keepParent local/update-live/B/Pult.app local/update-live/www/Pult.zip
SIGNATURE="$(.build/artifacts/sparkle/Sparkle/bin/sign_update --ed-key-file local/update-live/key/private-key.txt -p local/update-live/www/Pult.zip)"
python3 scripts/release_support.py appcast local/update-live/B/Pult.app/Contents/Info.plist local/update-live/www/Pult.zip "$SIGNATURE" docs/releases/0.3.0.md local/update-live/www/appcast.xml
python3 - <<'PY'
from pathlib import Path
import xml.etree.ElementTree as ET
p = Path('local/update-live/www/appcast.xml')
tree = ET.parse(p)
tree.find('./channel/item/enclosure').set('url', 'http://127.0.0.1:8765/Pult.zip')
tree.write(p, encoding='utf-8', xml_declaration=True)
Path('local/update-live/good-appcast.xml').write_bytes(p.read_bytes())
tree.find('./channel/item/enclosure').set('{http://www.andymatuschak.org/xml-namespaces/sparkle}edSignature', 'A' * 86 + '==')
tree.write(p, encoding='utf-8', xml_declaration=True)
PY
```

Если сертификата Pult Local Signing нет, задайте `PULT_SIGN_IDENTITY=-` до обеих сборок. Настоящий ключ Resources не меняется. Не публикуйте тестовые сборки.

## Прогон без кликов

У владельца обычно работает установленный Пульт. Прораб закрывает его на время прогона и дожидается завершения его помощника. Не запускайте установленную и тестовую копии одновременно: у них общий identifier, контейнер и настройки. Убедитесь заранее, что автообновление включено; если оно выключено, отсутствие помощника означает, что прогон пока невозможен. Контейнер и Keychain не удаляйте. Все команды этого раздела выполняет прораб вне песочницы инструмента; исполнителю запрещено управлять приложениями.

В отдельном терминале оставьте сервер работающим:

```bash
python3 -m http.server 8765 --bind 127.0.0.1 --directory local/update-live/www
```

Запустите A без активации окон:

```bash
open -g "$PWD/local/update-live/A/Pult.app"
```

После запуска именно A помощник должен остаться жив: в журнале появятся `Waiting for update handshake` и `started`. Запускать помощника вручную на этом шаге нельзя: это скрыло бы сбой запуска из песочницы. Если рукопожатия нет, через 10 секунд ожидаются `Update handshake timed out` и `stopped`.

Получите PID именно A для обычного AppleEvent quit. Повторяйте эту команду после каждого запуска A; она отказывает при отсутствии или неоднозначности процесса. UUID помощника больше не передаётся в аргументах: скрипт канала ниже получает его из hello.

```bash
PULT_PID="$(python3 - <<'PY'
from pathlib import Path
import subprocess
app = Path('local/update-live/A/Pult.app').resolve()
rows = subprocess.check_output(['/bin/ps', '-axo', 'pid=,command='], text=True).splitlines()
def matches(binary):
    found = []
    for row in rows:
        fields = row.strip().split(None, 1)
        if len(fields) == 2 and (fields[1] == str(binary) or fields[1].startswith(str(binary) + ' ')):
            found.append(fields)
    if len(found) != 1:
        raise SystemExit('Ожидался один процесс: ' + str(binary))
    return found[0]
pid, _ = matches(app / 'Contents/MacOS/Pult')
print(pid)
PY
)"
```

Следующая одна команда создаёт и запускает Swift-скрипт канала. Имя и формат соответствуют UpdateMessage.swift: `local.pult.updater.command`, object `UUID:check` или `UUID:install`, userInfo отсутствует. Скрипт принимает первый hello, запоминает его UUID, отправляет команду и слушает только этот сеанс до 90 секунд. Помощник повторяет hello каждые 5 секунд и после рукопожатия. До подтверждения команды скрипт повторяет её по hello, поэтому раннее сообщение до start не теряется. Скрипт не посылает start/cancel и не подменяет рукопожатие Пульта. В прогоне должен работать ровно один помощник. Последующие вызовы используют сохранённый скрипт. Сейчас лента содержит неверную подпись, поэтому ожидается error, а номер A остаётся 3:

```bash
cat > local/update-live/channel.swift <<'SWIFT' && swift -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX.sdk -target arm64-apple-macosx15.0 local/update-live/channel.swift check error
import Foundation
import Darwin
let args = CommandLine.arguments
guard args.count == 3, ["check", "install"].contains(args[1]),
      ["error", "ready", "installationRequested"].contains(args[2]) else { exit(2) }
let expected = args[2]
let center = DistributedNotificationCenter.default()
var session: UUID?
var acknowledged = false
let observer = center.addObserver(forName: Notification.Name("local.pult.updater.state"), object: nil, queue: .main) { note in
    guard note.userInfo == nil, let value = note.object as? String else { return }
    if value.count == 42, let hello = UUID(uuidString: String(value.prefix(36))), value == hello.uuidString + ":hello" {
        if session == nil { session = hello; print("session=" + hello.uuidString); fflush(stdout) }
        if session == hello && !acknowledged {
            center.postNotificationName(Notification.Name("local.pult.updater.command"), object: hello.uuidString + ":" + args[1], userInfo: nil, deliverImmediately: true)
        }
        return
    }
    guard let session, value.hasPrefix(session.uuidString + ":") else { return }
    let state = String(value.dropFirst(37))
    if state == "checking" || state == "installationRequested" { acknowledged = true }
    if state != "alive" { print(state); fflush(stdout) }
    if state == expected { exit(0) }
    if ["error", "permissionRequired", "installationFailed", "cancellationFailed"].contains(state) { exit(1) }
}
RunLoop.main.run(until: Date().addingTimeInterval(90))
center.removeObserver(observer)
fputs("Timed out waiting for hello or result\n", stderr)
exit(1)
SWIFT
```

Сверьте журнал: error должен соответствовать отказу подписи, а не HTTP/сетевой ошибке. Проверяйте версию напрямую с диска:

```bash
/usr/bin/log show --last 10m --style compact --predicate 'subsystem == "local.pult.updater" OR subsystem == "org.sparkle-project.Sparkle" OR process == "PultUpdater" OR process == "Autoupdate"'
/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' local/update-live/A/Pult.app/Contents/Info.plist
```

Восстановите правильную ленту, запросите проверку и дождитесь ready:

```bash
cp local/update-live/good-appcast.xml local/update-live/www/appcast.xml
swift -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX.sdk -target arm64-apple-macosx15.0 local/update-live/channel.swift check ready
```

После ready отправьте обычный quit A по AppleEvent, адресованный PID. Это не команда quit помощнику. Скрипт ограничивает ожидание ответа 20 секундами. Он не вызывает меню и не делает кликов:

```bash
swift -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX.sdk -target arm64-apple-macosx15.0 - "$PULT_PID" <<'SWIFT'
import AppKit
import Carbon
import Darwin
guard CommandLine.arguments.count == 2, let pid = Int32(CommandLine.arguments[1]) else { exit(2) }
let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEQuitApplication), targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid), returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
do { _ = try event.sendEvent(options: [.waitForReply], timeout: 20) }
catch { fputs("Quit failed: \(error)\n", stderr); exit(1) }
SWIFT
```

Пульт должен дождаться истории и начатого экспорта (не более 10 секунд), завершиться и остаться закрытым. Sparkle ставит B при выходе. Дождитесь номера 4 (не более 90 секунд) и ухода старого помощника:

```bash
python3 - <<'PY'
from pathlib import Path
import plistlib
import subprocess
import time
app = Path('local/update-live/A/Pult.app').resolve()
p = app / 'Contents/Info.plist'
binaries = [app / 'Contents/MacOS/Pult', app / 'Contents/Helpers/PultUpdater.app/Contents/MacOS/PultUpdater']
for attempt in range(90):
    rows = subprocess.check_output(['/bin/ps', '-axo', 'command='], text=True).splitlines()
    running = any(row == str(binary) or row.startswith(str(binary) + ' ') for row in rows for binary in binaries)
    try:
        if plistlib.loads(p.read_bytes())['CFBundleVersion'] == '4' and not running:
            print('PASS: version 4 installed; A and its helper are stopped')
            break
    except (OSError, ValueError):
        pass
    time.sleep(1)
else:
    raise SystemExit('FAIL: version 4 not installed or A/helper still running')
PY
ps -axo pid,ppid,command | /usr/bin/grep '[P]ultUpdater'
```

Для проверки именно обычного quit не оставляйте Пульт в простое на две минуты перед отправкой AppleEvent. Если A уже автоматически завершилась и перезапустилась до команды, это другой сценарий; восстановите A и повторите. Команда install нужна отдельно для проверки установочного запроса: после ready выполните следующую команду. Если простой меньше 120 секунд или открыто любое окно, Пульт должен остаться жив. Если условия выполнены, он ждёт HistoryShutdown, устанавливает B и запускается заново:

```bash
swift -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX.sdk -target arm64-apple-macosx15.0 local/update-live/channel.swift install installationRequested
```

## Отказ финальной замены без кликов

После закрытия тестового Пульта и ухода помощника восстановите A командой сборки выше (номер снова 3). Оставьте правильную ленту, запустите A, заново получите PID и выполните `check ready`. Только после ready запретите запись в родительский каталог, затем выполните обычный AppleEvent quit командой выше:

```bash
chmod a-w local/update-live/A
```

Ожидается отказ финальной замены в журнале, версия остаётся 3, запрос пароля не появляется. При обычном quit Пульт остаётся закрытым; ошибка сохраняется помощником и при следующем запуске передаётся состоянием installationFailed для строки настроек. Для проверки автоматического восстановления вместо AppleEvent отправьте `install installationRequested` после 120 секунд простоя: при отказе замены помощник запускает прежний Пульт с `--update-failed` и выходит. Новая копия не должна оставлять двух помощников. Сверьте номер, журнал и процессы, затем обязательно верните права:

```bash
/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' local/update-live/A/Pult.app/Contents/Info.plist
/usr/bin/log show --last 10m --style compact --predicate 'subsystem == "local.pult.updater" OR subsystem == "org.sparkle-project.Sparkle" OR process == "PultUpdater" OR process == "Autoupdate"'
ps -axo pid,ppid,command | /usr/bin/grep '[P]ultUpdater'
chmod u+w local/update-live/A
```

Если замена вопреки chmod удалась, отказ не проверен: нужен реально запрещённый для записи каталог или отказ App Management. Если до ready получено permissionRequired, проверена предварительная проверка прав, а не финальная замена. Ошибки подписи и установки должны быть видны в журнале; содержимое буфера и набранные слова не журналируются.

В конце закройте тестовую копию, дождитесь ухода помощника, остановите HTTP-сервер и запустите установленный Пульт владельца. Тестовые переменные очистите:

```bash
unset PULT_FEED_URL PULT_SPARKLE_PUBLIC_KEY_FILE PULT_SIGN_IDENTITY
```
