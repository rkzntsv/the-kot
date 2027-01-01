import AppKit
import Carbon

// Types text key by key through KeyboardMonitor and checks what ends up on "screen".
// The layout is simulated (FakeInput), so the test never touches the system keyboard layout.
// "⌥" is an Option tap, "⏎" is Enter. Characters missing from the current layout are typed after Ctrl+Space.

setvbuf(stdout, nil, _IONBF, 0)

let cases: [(input: String, start: String, want: String)] = [
    // Basic conversion.
    ("ghbdtn rfr ltkf ", "en", "привет как дела "),
    ("руддщ цщкдв ", "ru", "hello world "),
    ("vfvf vskf hfve ", "en", "мама мыла раму "),
    ("rjvgm.nth ", "en", "компьютер "),
    ("ghbd ", "en", "прив "),
    // Typos in the right layout stay.
    ("reyurn ", "en", "reyurn "),
    ("dtring ", "en", "dtring "),
    ("return ", "en", "return "),
    // Short words with the next one.
    ("f ghbdtn ", "en", "а привет "),
    ("шт english ", "ru", "in english "),
    ("иге ", "ru", "but "),
    ("на пшерги ", "ru", "на github "),
    ("лгиусед ", "ru", "kubectl "),
    ("ошкф ", "ru", "jira "),
    ("ubnkf, ", "en", "гитлаб "),
    ("abxf ", "en", "фича "),
    ("cjpdjy ", "en", "созвон "),
    ("ok иге why ", "en", "ok but why "),
    ("иге why ", "ru", "but why "),
    ("привет иге ", "ru", "привет but "),
    ("5 шт ", "ru", "5 шт "),
    ("2025 ujl ", "en", "2025 год "),
    // Lone letters next to acronyms and numbers.
    ("RU b EN ", "en", "RU и EN "),
    ("API f SDK ", "en", "API а SDK "),
    ("2 b 3 ", "en", "2 и 3 "),
    ("v2 b v3 ", "en", "v2 и v3 "),
    ("RU b english ", "en", "RU и english "),
    ("API b version ", "en", "API и version "),
    ("API z ghbdtn ", "en", "API я привет "),
    ("1. b ghbdtn ", "en", "1. и привет "),
    ("The Cot, f The Cot ", "en", "The Cot, а The Cot "),
    ("cats f dogs ", "en", "cats а dogs "),
    ("yes j ghbdtn ", "en", "yes о привет "),
    ("gen z memes ", "en", "gen z memes "),
    ("plan b API ", "en", "plan b API "),
    ("plan b english ", "en", "plan b english "),
    ("option b ", "en", "option b "),
    ("b careful ", "en", "b careful "),
    ("r u ok ", "en", "r u ok "),
    ("RU b ", "en", "RU b "),
    ("b ", "en", "b "),
    ("I b ", "en", "I b "),
    ("x b y ", "en", "x b y "),
    ("ok b ", "en", "ok b "),
    ("NASA z ", "en", "NASA z "),
    ("- b API ", "en", "- b API "),
    ("c++ b java ", "en", "c++ b java "),
    ("Zona b Happ ", "en", "Zona и Happ "),
    ("meta b make ", "en", "meta и make "),
    ("bdui b main-page-frontend ", "en", "bdui и main-page-frontend "),
    ("vitamin b complex ", "en", "vitamin b complex "),
    ("СВТ ", "ru", "СВТ "),
    ("ЯЙЧ ⌥ЯЙЧ ", "ru", "ZQX ZQX "),
    // A word unknown in both languages goes with the next word.
    ("ящтф app ", "ru", "zona app "),
    ("ящтф фзз ", "ru", "zona app "),
    ("ckfr ghbdtn ", "en", "слак привет "),
    // ...but slang, names and brands in their own layout stay.
    ("чекнуть github ", "ru", "чекнуть github "),
    ("задеплоить docker ", "ru", "задеплоить docker "),
    ("пушнуть commit ", "ru", "пушнуть commit "),
    ("кубер cluster ", "ru", "кубер cluster "),
    ("питон script ", "ru", "питон script "),
    ("Сбер app ", "ru", "Сбер app "),
    ("Авито app ", "ru", "Авито app "),
    ("Озон app ", "ru", "Озон app "),
    ("тинькоф bank ", "ru", "тинькоф bank "),
    ("зум call ", "ru", "зум call "),
    ("гитлаб pipeline ", "ru", "гитлаб pipeline "),
    ("yandex приложение ", "en", "yandex приложение "),
    ("figma макет ", "en", "figma макет "),
    ("jira задача ", "en", "jira задача "),
    ("kubectl команда ", "en", "kubectl команда "),
    ("nginx конфиг ", "en", "nginx конфиг "),
    ("vite сборка ", "en", "vite сборка "),
    ("tutu поезд ", "en", "tutu поезд "),
    ("ozon заказ ", "en", "ozon заказ "),
    ("avito объявление ", "en", "avito объявление "),
    // Letters on punctuation keys, punctuation, case.
    (";tyf ", "en", "жена "),
    (",snm ", "en", "быть "),
    ("[jhjij ", "en", "хорошо "),
    (".vjh ", "en", "юмор "),
    ("'njn ", "en", "этот "),
    ("bp-pf ", "en", "из-за "),
    ("ghbdtn! ", "en", "привет! "),
    ("ghbdtn. ", "en", "привет. "),
    ("ghbdtn? ", "en", "привет? "),
    ("Ghbdtn ", "en", "Привет "),
    ("GHBDTN ", "en", "ПРИВЕТ "),
    ("yt pyf. ", "en", "не знаю "),
    ("pltcm ", "en", "здесь "),
    ("щл ", "ru", "ok "),
    ("ok ", "en", "ok "),
    // Things that are not words.
    ("https://ya.ru ", "en", "https://ya.ru "),
    ("ivan@mail.ru ", "en", "ivan@mail.ru "),
    ("P@ssw0rd ", "en", "P@ssw0rd "),
    ("Hfp;tdfn1 ", "en", "Hfp;tdfn1 "),
    ("v1.2.3 ", "en", "v1.2.3 "),
    ("10:30 ", "en", "10:30 "),
    ("feature/ABC-123 ", "en", "feature/ABC-123 "),
    // Wrong-layout punctuation in the right layout, and double capitals.
    ("пирогб ", "ru", "пирог, "),
    ("рубю ", "ru", "руб. "),
    ("ПРивет ", "ru", "Привет "),
    ("HEllo ", "en", "Hello "),
    ("GHbdtn ", "en", "Привет "),
    ("IDs ", "en", "IDs "),
    ("URLs ", "en", "URLs "),
    ("MacOS ", "en", "MacOS "),
    // Enter with a modifier sends the message in many chats: the word is fixed first.
    ("ghbdtn⌤", "en", "привет⏎"),
    ("rfr⌤", "en", "как⏎"),
    ("ghbdtn ⌥⌤", "en", "ghbdtn ⏎"),
    // Option and Enter.
    ("ghbdtn ⌥", "en", "ghbdtn "),
    ("ghbdtn⌥", "en", "ghbdtn"),
    ("ghbd⌥", "en", "ghbd"),
    ("ghbd⌥⌥", "en", "прив"),
    ("ab⌥", "en", "фи"),
    ("ab⌥⌥", "en", "ab"),
    ("ghbdtn⏎⌥", "en", "привет⏎"),
    ("ab⏎⌥", "en", "ab⏎"),
    ("шт ⌥", "ru", "шт "),
    ("RU b EN ⌥", "en", "RU b EN "),
    ("ящтф ⌥", "ru", "ящтф "),
    // Numbers with units, identifiers, words that look like names in the other language.
    ("32зч ", "ru", "32px "),
    ("5П ", "ru", "5G "),
    ("10кг ", "ru", "10кг "),
    ("220в ", "ru", "220в "),
    ("3d ", "en", "3d "),
    ("3в ", "ru", "3в "),
    ("на ьфсб если ", "ru", "на mac, если "),
    ("дуб ", "ru", "дуб "),
    ("2ю5ь ", "ru", "2.5m "),
    ("2ю5 ", "ru", "2.5 "),
    ("кэш ", "ru", "кэш "),
    ("epub dc. ", "en", "epub всю "),
    ("рще_ещгкы ", "ru", "hot_tours "),
    ("еуфь ", "ru", "team "),
    ("вуефшды ", "ru", "details "),
    // Option keeps the number: "." between digits stays.
    ("14.51%⌥", "ru", "14.51$"),
]

/// Same, with "switch while typing" off: only word boundaries decide.
let casesOnSpace: [(input: String, start: String, want: String)] = [
    ("ящтф app ", "ru", "zona app "),
    ("ckfr ghbdtn ", "en", "слак привет "),
    ("cjpdjy ghbdtn ", "en", "созвон привет "),
    ("чекнуть github ", "ru", "чекнуть github "),
    ("kubectl команда ", "en", "kubectl команда "),
    ("ящтф app ⌥", "ru", "ящтф app "),
]

/// What is learned / excepted after a sequence.
let learning: [(input: String, start: String, learned: [String], exception: String?)] = [
    ("ghbdtn  ⌥", "en", [], "ghbdtn"),
    ("ghbdtn ⌥⌥", "en", [], nil),
    ("ghbdtn  ⌥⌥", "en", [], nil),
    ("ghbd⌥⌥ ", "en", [], nil),
    ("cf,nfcrf  ⌥", "en", ["сабтаска"], nil),
    ("cf,nfcrf  ⌥⌥", "en", [], nil),
    ("клятеым\"пьфшдюсщь⌥ ", "ru", ["rkzntsv"], nil),
]
let watched = ["ghbdtn", "ghbd", "прив", "сабтаска", "cf,nfcrf", "rkzntsv", "zqx"]

MainActor.assumeIsolated {
    let layouts = KeyboardLayouts()
    guard let ru = layouts.layout(language: "ru"), let en = layouts.layout(language: "en") else {
        print("Russian and English layouts are required"); exit(1)
    }
    let monitor = KeyboardMonitor()
    let settings = Settings.shared
    let savedExceptions = settings.exceptions
    let savedLearned = settings.learnedWords

    @MainActor func wait(_ seconds: Double) { RunLoop.current.run(until: Date() + seconds) }

    @MainActor func key(_ code: UInt16, flags: CGEventFlags = []) -> Bool {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
        event.flags = flags
        return monitor.handle(type: .keyDown, event: event)
    }

    @MainActor func type(_ text: String, startIn start: KeyboardLayout) -> String {
        start.select(); wait(0.2)
        monitor.resetAll()
        Screen.text = ""
        for ch in text {
            switch ch {
            case "⌥":
                for flags in [CGEventFlags.maskAlternate, []] {
                    let event = CGEvent(keyboardEventSource: nil, virtualKey: 58, keyDown: flags != [])!
                    event.type = .flagsChanged
                    event.flags = flags
                    _ = monitor.handle(type: .flagsChanged, event: event)
                }
            case "⏎":
                if !key(36) { Screen.text += "⏎" }
            case "⌤":
                if !key(36, flags: .maskCommand) { Screen.text += "⏎" }
            case " ":
                if !key(49) { Screen.text += " " }
            default:
                var layout = layouts.current!
                if start.strokesByCharacter[ch] == nil && layout.strokesByCharacter[ch] == nil {
                    _ = key(49, flags: .maskControl)
                    (layout === en ? ru : en).select(); wait(0.1)
                    layout = layouts.current!
                }
                let stroke = start.strokesByCharacter[ch] ?? layout.strokesByCharacter[ch]!
                if !key(stroke.keyCode, flags: stroke.shift ? .maskShift : []) {
                    Screen.text += layout.character(for: stroke) ?? ""
                }
            }
            wait(0.05)
        }
        return Screen.text
    }

    @MainActor func reset() {
        settings.clearExceptions()
        settings.learnedWords.subtracting(savedLearned).forEach(settings.forget)
        watched.forEach(settings.forget)
    }

    var failures = 0
    for test in cases {
        reset()
        let got = type(test.input, startIn: test.start == "ru" ? ru : en)
        if got != test.want {
            failures += 1
            print("✗ \(test.input.debugDescription) → \(got.debugDescription), want \(test.want.debugDescription)")
        }
    }
    let switchWhileTyping = settings.switchWhileTyping
    settings.switchWhileTyping = false
    for test in casesOnSpace {
        reset()
        let got = type(test.input, startIn: test.start == "ru" ? ru : en)
        if got != test.want {
            failures += 1
            print("✗ (on space) \(test.input.debugDescription) → \(got.debugDescription), want \(test.want.debugDescription)")
        }
    }
    settings.switchWhileTyping = switchWhileTyping
    for test in learning {
        reset()
        _ = type(test.input, startIn: test.start == "ru" ? ru : en)
        let learned = watched.filter(settings.isLearned)
        let exceptions = watched.filter(settings.isException)
        if learned != test.learned || exceptions != (test.exception.map { [$0] } ?? []) {
            failures += 1
            print("✗ \(test.input.debugDescription): learned \(learned), exceptions \(exceptions)")
        }
    }
    reset()
    savedExceptions.forEach(settings.addException)
    settings.learnedWords.subtracting(savedLearned).forEach(settings.forget)
    savedLearned.forEach(settings.learn)
    let total = cases.count + casesOnSpace.count + learning.count
    print("\(total - failures)/\(total) passed")
    if failures > 0 { exit(1) }
}
