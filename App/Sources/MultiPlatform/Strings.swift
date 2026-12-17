import SwiftUI

// Every word the window shows, in three languages: English, Russian, Uzbek.

enum Lang: String, CaseIterable { case en, ru, uz
    var title: String { ["en": "English", "ru": "Русский", "uz": "O‘zbekcha"][rawValue]! }
}
enum Look: String, CaseIterable { case system, dark, light }

func launchArg(_ k: String) -> String? {
    let a = CommandLine.arguments
    return a.firstIndex(of: k).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil }
}

@MainActor
final class Prefs: ObservableObject {
    static let shared = Prefs()
    private let d = UserDefaults.standard
    @Published var lang: Lang { didSet { d.set(lang.rawValue, forKey: "lang"); currentLang = lang } }
    @Published var look: Look { didSet { d.set(look.rawValue, forKey: "look"); applyLook() } }
    @Published var grid: Bool { didSet { d.set(grid, forKey: "grid") } }
    private init() {
        let sys = Lang(rawValue: String(Locale.preferredLanguages.first?.prefix(2) ?? "en")) ?? .en
        // --lang / --look show a state for a check without saving it.
        lang = Lang(rawValue: launchArg("--lang") ?? d.string(forKey: "lang") ?? "") ?? sys
        look = Look(rawValue: launchArg("--look") ?? d.string(forKey: "look") ?? "") ?? .dark
        grid = launchArg("--view").map { $0 == "grid" } ?? (d.object(forKey: "grid") as? Bool ?? true)
        currentLang = lang
    }
    func applyLook() {
        NSApp?.appearance = look == .system ? nil : NSAppearance(named: look == .dark ? .darkAqua : .aqua)
    }
}

nonisolated(unsafe) var currentLang: Lang = .en

/// `L("key", "a")` puts "a" where the text has %@.
func L(_ key: String, _ args: CVarArg...) -> String {
    guard let row = T[key] else { return key }
    let s = row[currentLang == .en ? 0 : currentLang == .ru ? 1 : 2]
    return args.isEmpty ? s : String(format: s, arguments: args)
}

let T: [String: [String]] = [
    "devices": ["Devices", "Устройства", "Qurilmalar"],
    "versions": ["Systems", "Системы", "Tizimlar"],
    "trash": ["Trash", "Корзина", "Savat"],
    "settings": ["Settings", "Настройки", "Sozlamalar"],
    "search": ["Search", "Поиск", "Qidirish"],
    "newDevice": ["New device", "Новое устройство", "Yangi qurilma"],
    "all": ["All", "Все", "Hammasi"],
    "running": ["Running", "Запущены", "Ishlayapti"],
    "off": ["Off", "Выключены", "O‘chiq"],
    "rooted": ["Root", "Root", "Root"],
    "stRunning": ["running", "работает", "ishlayapti"],
    "stOff": ["off", "выключено", "o‘chiq"],
    "start": ["Start", "Запустить", "Yoqish"],
    "stop": ["Stop", "Остановить", "O‘chirish"],
    "coldStart": ["Start from scratch", "Запустить с нуля", "Noldan yoqish"],
    "refresh": ["Refresh", "Обновить", "Yangilash"],
    "viewGrid": ["Grid", "Плитка", "Katak"],
    "viewList": ["List", "Список", "Ro‘yxat"],
    "back": ["Back", "Назад", "Orqaga"],
    "more": ["More actions…", "Другие действия…", "Boshqa amallar…"],
    "select": ["Select", "Выбрать", "Tanlash"],
    "selectedN": ["%d selected", "Выбрано: %d", "%d ta tanlandi"],
    "clear": ["Clear", "Сбросить", "Bekor qilish"],
    "delete": ["Delete", "Удалить", "O‘chirib tashlash"],
    "deleteTitle": ["Move “%@” to Trash?", "Переместить «%@» в корзину?", "“%@” savatga o‘tkazilsinmi?"],
    "deleteMany": ["Move %d devices to Trash?", "Переместить устройства в корзину: %d?", "%d ta qurilma savatga o‘tkazilsinmi?"],
    "deleteBody": ["Apps, files and accounts inside stay with it. You can restore it from the Trash page.",
                   "Приложения, файлы и аккаунты останутся внутри. Вернуть устройство можно на странице «Корзина».",
                   "Ichidagi ilova, fayl va akkauntlar saqlanadi. «Savat» sahifasidan qaytarish mumkin."],
    "toTrash": ["Move to Trash", "В корзину", "Savatga o‘tkazish"],
    "cancel": ["Cancel", "Отмена", "Bekor qilish"],
    "close": ["Close", "Закрыть", "Yopish"],
    "emptyTitle": ["No devices yet", "Устройств пока нет", "Hali qurilma yo‘q"],
    "emptyBody": ["Create an Android phone and it appears here.", "Создайте Android-телефон, и он появится здесь.", "Android telefon yarating, u shu yerda ko‘rinadi."],
    "noMatch": ["Nothing matches", "Ничего не найдено", "Hech narsa topilmadi"],
    "noMatchBody": ["Try another name or filter.", "Попробуйте другое имя или фильтр.", "Boshqa nom yoki filtrni sinab ko‘ring."],
    "memUse": ["%d running · %d GB of this Mac’s %d GB assigned", "Запущено: %d · выделено %d ГБ из %d ГБ", "%d ta ishlayapti · Mac xotirasidan %d GB ajratilgan (jami %d GB)"],
    "memWarn": ["Little memory is left for macOS. Stop a device or choose Light.", "Для macOS осталось мало памяти. Остановите устройство или выберите «Лёгкий».", "macOS uchun xotira kam qoldi. Bitta qurilmani o‘chiring yoki «Yengil»ni tanlang."],
    // detail
    "tools": ["Tools", "Инструменты", "Asboblar"],
    "installApk": ["Install app", "Установить приложение", "Ilova o‘rnatish"],
    "installApkSub": ["Choose .apk files or drop them here", "Выберите .apk или перетащите их сюда", ".apk fayl tanlang yoki shu yerga tashlang"],
    "chooseApk": ["Choose…", "Выбрать…", "Tanlash…"],
    "screenshot": ["Screenshot", "Снимок экрана", "Ekran rasmi"],
    "screenshotSub": ["Saved to the Desktop in full size", "Сохраняется на рабочий стол в полном размере", "Asl o‘lchamda ish stoliga saqlanadi"],
    "mShotOff": ["Start the device first", "Сначала запустите устройство", "Avval qurilmani yoqing"],
    "takeShot": ["Take", "Сделать", "Olish"],
    "clone": ["Clone", "Клонировать", "Nusxalash"],
    "cloneSub": ["Independent copies with the same apps", "Независимые копии с теми же приложениями", "Ichidagi ilovalari bilan mustaqil nusxalar"],
    "coldSub": ["Skips the saved state. Helps when the device is stuck", "Без сохранённого состояния. Помогает, если устройство зависло", "Saqlangan holatsiz yoqadi. Qurilma qotib qolsa yordam beradi"],
    "openFolder": ["Show in Finder", "Показать в Finder", "Finder’da ko‘rsatish"],
    "openLog": ["Open log", "Открыть журнал", "Jurnalni ochish"],
    "needOff": ["Stop the device first", "Сначала остановите устройство", "Avval qurilmani o‘chiring"],
    "config": ["Device settings", "Параметры устройства", "Qurilma sozlamalari"],
    "name": ["Name", "Имя", "Nomi"],
    "screen": ["Screen", "Экран", "Ekran"],
    "power": ["Performance", "Производительность", "Tezlik"],
    "pLight": ["Light", "Лёгкий", "Yengil"],
    "pMid": ["Balanced", "Средний", "O‘rtacha"],
    "pFast": ["Fast", "Быстрый", "Tez"],
    "memory": ["Memory", "Память", "Xotira"],
    "cores": ["CPU cores", "Ядра", "Yadrolar"],
    "save": ["Save", "Сохранить", "Saqlash"],
    "applyNext": ["Applies the next time it starts.", "Применится при следующем запуске.", "Keyingi yoqilganda kuchga kiradi."],
    "lockedRunning": ["Stop the device to change these.", "Остановите устройство, чтобы изменить.", "O‘zgartirish uchun qurilmani o‘chiring."],
    "disk": ["on disk", "на диске", "diskda"],
    "customScreen": ["Current", "Текущий", "Hozirgi"],
    // new
    "stepVersion": ["Android version", "Версия Android", "Android versiyasi"],
    "stepType": ["Type", "Тип", "Turi"],
    "stepScreen": ["Screen", "Экран", "Ekran"],
    "stepSystem": ["System", "Система", "Tizim"],
    "scrFull": ["Phone, Full HD", "Телефон, Full HD", "Telefon, Full HD"],
    "scrSmall": ["Phone, HD", "Телефон, HD", "Telefon, HD"],
    "scrQuad": ["Phone, Quad HD", "Телефон, Quad HD", "Telefon, Quad HD"],
    "scrTab": ["Tablet, small", "Планшет, малый", "Planshet, kichik"],
    "scrTabBig": ["Tablet, large", "Планшет, большой", "Planshet, katta"],
    "scrWide": ["Widescreen", "Широкий экран", "Keng ekran"],
    "withPlay": ["With Google Play", "С Google Play", "Google Play bor"],
    "noPlay": ["Without Google Play", "Без Google Play", "Google Play yo‘q"],
    "openSource": ["Open source", "Открытый код", "Ochiq kodli"],
    "losNote": ["Open-source Android without a phone maker’s changes. Downloaded and installed with one press.",
                "Открытый Android без изменений производителя телефона. Загружается и устанавливается одной кнопкой.",
                "Telefon firmasi o‘zgartirmagan ochiq kodli Android. Bir bosishda yuklanib, o‘rnatiladi."],
    "losNone": ["The list of systems did not load.", "Список систем не загрузился.", "Tizimlar ro‘yxati yuklanmadi."],
    "gbDl": ["%@ GB download", "загрузка %@ ГБ", "%@ GB yuklanadi"],
    "notTried": ["not started yet", "ещё не запускалась", "hali sinalmagan"],
    "startsNo": ["did not start here", "здесь не запустилась", "bu yerda ochilmagan"],
    "mk1": ["1. Download the file", "1. Загрузите файл", "1. Faylni yuklab oling"],
    "mk1sub": ["%@ for Android %@. An unofficial copy made by other people, 2–7 GB.", "%@ для Android %@. Неофициальная сборка других людей, 2–7 ГБ.", "%@, Android %@. Boshqalar yig‘gan norasmiy nusxa, 2–7 GB."],
    "mk2": ["2. Choose it here", "2. Выберите его здесь", "2. Uni shu yerda tanlang"],
    "mk2sub": ["MultiPlatform puts it into the emulator and checks that it starts", "MultiPlatform вставит его в эмулятор и проверит запуск", "MultiPlatform uni emulatorga joylab, ochilishini tekshiradi"],
    "mkOwn": ["Another file", "Другой файл", "Boshqa fayl"],
    "mkOwnSub": ["%@ from a file of your own (.zip, .img, .7z)", "%@ из вашего файла (.zip, .img, .7z)", "%@, o‘zingizdagi fayldan (.zip, .img, .7z)"],
    "sysNoRoom": ["%@ needs %@ of free disk space while it is made, and there is %@.", "Для установки %@ нужно %@ свободного места, а есть %@.", "%@ ni o‘rnatish uchun diskda %@ bo‘sh joy kerak, hozir %@ bor."],
    "mkReal": ["Or test on a real phone", "Или проверьте на настоящем телефоне", "Yoki haqiqiy telefonda sinang"],
    "mkRealSub": ["Over the internet, with the maker’s own system. Has a free part", "Через интернет, с системой самого производителя. Есть бесплатная часть", "Internet orqali, firmaning asl tizimida. Bepul qismi bor"],
    "mkNote": ["These files are the maker’s property. MultiPlatform does not host them, and not every one starts.",
               "Эти файлы принадлежат производителю. MultiPlatform их не хранит, и запускается не каждый.",
               "Bu fayllar firmaning mulki. MultiPlatform ularni saqlamaydi, hammasi ham ochilavermaydi."],
    "mkGet": ["Unofficial copies made by other people, downloaded from SourceForge. Each was started in this emulator before it was listed.",
              "Неофициальные сборки других людей, загружаются с SourceForge. Каждая сначала проверена в этом эмуляторе.",
              "Boshqalar yig‘gan norasmiy nusxalar, SourceForge’dan yuklanadi. Har biri ro‘yxatga qo‘shishdan oldin shu emulatorda ochib ko‘rilgan."],
    "openPage": ["Open page", "Открыть сайт", "Saytni ochish"],
    "fileVersion": ["Android version of this file", "Версия Android в этом файле", "Bu fayldagi Android versiyasi"],
    "pickFirst": ["Choose a file first", "Сначала выберите файл", "Avval fayl tanlang"],
    "sysNoStart": ["%@ did not start in the emulator. Try another file of the same system.", "%@ не запустилась в эмуляторе. Попробуйте другой файл этой системы.", "%@ emulatorda ochilmadi. Shu tizimning boshqa faylini sinab ko‘ring."],
    "mNoSystem": ["The system %@ is missing on this Mac", "Системы %@ нет на этом Mac", "%@ tizimi bu Mac’da yo‘q"],
    "sysDelTitle": ["Remove %@?", "Удалить %@?", "%@ olib tashlansinmi?"],
    "installed": ["downloaded", "загружена", "yuklangan"],
    "needDl": ["1.5–2 GB download", "загрузка 1,5–2 ГБ", "1,5–2 GB yuklanadi"],
    "howMany": ["How many", "Сколько", "Nechta"],
    "create": ["Create", "Создать", "Yaratish"],
    "kPlay": ["Google Play and Chrome, like an ordinary phone.", "Google Play и Chrome, как на обычном телефоне.", "Google Play va Chrome bor, oddiy telefondek."],
    "kPlayRoot": ["Google Play plus root through Magisk. Some apps may notice root.", "Google Play и root через Magisk. Некоторые приложения могут заметить root.", "Google Play va Magisk orqali root. Ba’zi ilovalar root’ni sezishi mumkin."],
    "kRoot": ["Root and a writable system, without Google Play.", "Root и система с записью, без Google Play.", "Root va yoziladigan tizim, Google Play’siz."],
    "rootOk": ["Tested: root works on Android %@.", "Проверено: root работает на Android %@.", "Tekshirilgan: Android %@ da root ishlaydi."],
    "rootBad": ["Tested: root does not work on Android %@. Choose Root instead.", "Проверено: на Android %@ root не работает. Выберите «Root».", "Tekshirilgan: Android %@ da root ishlamaydi. «Root» turini tanlang."],
    "rootUnk": ["Not tested on Android %@. If root fails, you get an ordinary Play Store device.", "На Android %@ не проверено. Если root не встанет, получится обычное устройство с Play Store.", "Android %@ da tekshirilmagan. Root o‘rnashmasa, oddiy Play Store qurilmasi qoladi."],
    // versions
    "versionsNote": ["Each version is downloaded once and shared by all its devices.", "Каждая версия загружается один раз и общая для всех её устройств.", "Har versiya bir marta yuklanadi va barcha qurilmalari uchun umumiy."],
    "download": ["Download", "Загрузить", "Yuklab olish"],
    "usedBy": ["used by %d", "используют: %d", "%d ta qurilma ishlatadi"],
    "unused": ["not used", "не используется", "ishlatilmayapti"],
    "inUse": ["Used by a device or one in the Trash", "Используется устройством, возможно, из корзины", "Qurilma ishlatyapti (savatdagisi ham hisob)"],
    "imgDelTitle": ["Remove Android %@ (%@)?", "Удалить Android %@ (%@)?", "Android %@ (%@) olib tashlansinmi?"],
    "imgDelBody": ["The files go to the macOS Trash. They can be downloaded again.", "Файлы попадут в корзину macOS. Их можно загрузить снова.", "Fayllar macOS savatiga o‘tadi. Ularni qayta yuklash mumkin."],
    // trash
    "trashNote": ["Deleted devices wait here until you restore them or empty the Trash.", "Удалённые устройства хранятся здесь, пока вы их не вернёте или не очистите корзину.", "O‘chirilgan qurilmalar qaytarilguncha yoki savat bo‘shatilguncha shu yerda turadi."],
    "trashEmpty": ["The Trash is empty", "Корзина пуста", "Savat bo‘sh"],
    "trashEmptyBody": ["A deleted device comes here first.", "Удалённое устройство сначала попадает сюда.", "O‘chirilgan qurilma avval shu yerga tushadi."],
    "restore": ["Restore", "Вернуть", "Qaytarish"],
    "emptyTrash": ["Empty Trash", "Очистить корзину", "Savatni bo‘shatish"],
    "emptyAsk": ["Erase %d device(s) for good?", "Стереть устройства навсегда: %d?", "%d ta qurilma butunlay o‘chirilsinmi?"],
    "emptyAskBody": ["Everything inside them is erased. This cannot be undone.", "Всё содержимое будет стёрто. Отменить нельзя.", "Ichidagi hamma narsa o‘chadi. Buni qaytarib bo‘lmaydi."],
    "deletedOn": ["deleted %@", "удалено %@", "o‘chirilgan: %@"],
    // settings
    "theme": ["Theme", "Тема", "Mavzu"],
    "dark": ["Dark", "Тёмная", "Qorong‘i"], "light": ["Light", "Светлая", "Yorug‘"], "system": ["System", "Системная", "Tizimdagidek"],
    "language": ["Language", "Язык", "Til"],
    "storage": ["Device storage", "Папка устройств", "Qurilmalar papkasi"],
    "open": ["Open", "Открыть", "Ochish"],
    "version": ["Version %@", "Версия %@", "Versiya %@"],
    "checkUpd": ["Check for updates", "Проверить обновления", "Yangilanishni tekshirish"],
    "checking": ["Checking…", "Проверка…", "Tekshirilmoqda…"],
    "upToDate": ["You have the latest version.", "У вас последняя версия.", "Sizda eng oxirgi versiya."],
    "updFail": ["Could not reach GitHub.", "Не удалось связаться с GitHub.", "GitHub’ga ulanib bo‘lmadi."],
    "updateTo": ["Update to %@", "Обновить до %@", "%@ ga yangilash"],
    // job
    "working": ["Working…", "Выполняется…", "Bajarilmoqda…"],
    "done": ["Done", "Готово", "Tayyor"],
    "failed": ["Did not finish", "Не завершено", "Tugallanmadi"],
    "details": ["Details", "Подробности", "Tafsilotlar"],
    // setup
    "setupTitle": ["Set up the Android emulator", "Установка эмулятора Android", "Android emulatorini o‘rnatish"],
    "setupBody": ["MultiPlatform runs Google’s official emulator, which is not on this Mac yet. About 1.5 GB is downloaded once, then 1.5–2 GB for each Android version.",
                  "MultiPlatform использует официальный эмулятор Google, которого пока нет на этом Mac. Один раз загрузится около 1,5 ГБ, затем по 1,5–2 ГБ на каждую версию Android.",
                  "MultiPlatform Google’ning rasmiy emulatorida ishlaydi, u hali bu Mac’da yo‘q. Bir marta 1,5 GB atrofida, keyin har Android versiyasi uchun 1,5–2 GB yuklanadi."],
    "setupA": ["Android tools and emulator (Google)", "Инструменты и эмулятор Android (Google)", "Android asboblari va emulator (Google)"],
    "setupB": ["Java for these tools, if the Mac has none (Temurin 17)", "Java для них, если её нет (Temurin 17)", "Ular uchun Java, agar Mac’da bo‘lmasa (Temurin 17)"],
    "setupLic": ["By installing you accept Google’s [Android SDK licence](https://developer.android.com/studio/terms).", "Устанавливая, вы принимаете [лицензию Android SDK](https://developer.android.com/studio/terms) Google.", "O‘rnatish bilan Google’ning [Android SDK litsenziyasini](https://developer.android.com/studio/terms) qabul qilasiz."],
    "setupGo": ["Accept and install", "Принять и установить", "Qabul qilish va o‘rnatish"],
    "setupRetry": ["Try again", "Повторить", "Qayta urinish"],
    "setupFail": ["Setup failed. Check the internet connection.", "Установка не удалась. Проверьте интернет.", "O‘rnatilmadi. Internetni tekshiring."],
    "continue": ["Continue", "Продолжить", "Davom etish"],
    // messages
    "mStarting": ["Starting %@…", "Запуск %@…", "%@ yoqilmoqda…"],
    "mStopping": ["Stopping %@…", "Остановка %@…", "%@ o‘chirilmoqda…"],
    "mStartFail": ["Could not start %@", "Не удалось запустить %@", "%@ yoqilmadi"],
    "mNoSpace": ["the disk is too full. Free at least 13 GB", "на диске мало места. Освободите хотя бы 13 ГБ", "diskda joy yetmaydi. Kamida 13 GB bo‘shating"],
    "mNoRootImg": ["%@: the root boot image is missing", "%@: нет root-образа", "%@: root fayli topilmadi"],
    "mTrashed": ["%@ is in the Trash", "%@ в корзине", "%@ savatga o‘tdi"],
    "mRestored": ["%@ is restored", "%@ восстановлено", "%@ qaytarildi"],
    "mCloned": ["Created copies: %d", "Создано копий: %d", "%d ta nusxa yaratildi"],
    "mCloneFail": ["Could not clone %@", "Не удалось клонировать %@", "%@ nusxalanmadi"],
    "mSaved": ["Saved", "Сохранено", "Saqlandi"],
    "mSaveFail": ["Could not save the settings", "Не удалось сохранить", "Sozlamalar saqlanmadi"],
    "mMoveFail": ["Could not move %@", "Не удалось переместить %@", "%@ ko‘chirilmadi"],
    "mWaitBoot": ["Waiting for %@ to start…", "Ждём запуска %@…", "%@ yoqilishi kutilmoqda…"],
    "mInstalling": ["Installing %@…", "Установка %@…", "%@ o‘rnatilmoqda…"],
    "mInstalled": ["Installed: %@", "Установлено: %@", "O‘rnatildi: %@"],
    "mInstallFail": ["Not installed: %@ (%@)", "Не установлено: %@ (%@)", "O‘rnatilmadi: %@ (%@)"],
    "mShot": ["Screenshot saved to the Desktop", "Снимок сохранён на рабочем столе", "Ekran rasmi ish stoliga saqlandi"],
    "mShotFail": ["Could not take a screenshot", "Не удалось сделать снимок", "Ekran rasmi olinmadi"],
    "mImgGone": ["%@ was removed", "Удалено: %@", "%@ olib tashlandi"],
    "mEmptied": ["The Trash is empty", "Корзина очищена", "Savat bo‘shatildi"],
]
