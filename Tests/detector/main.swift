import AppKit

// Checks the detector on word lists, without typing: no layout is switched.
// 1. Words typed in the wrong layout must be fixed (while typing or on space).
// 2. Typos made in the right layout (a neighbouring key) must not switch the layout mid-word.
// 3. Slang, names and brands typed in the right layout must stay.

setvbuf(stdout, nil, _IONBF, 0)

let english = """
    the about would there their which people because through should before government company something important
    between example different following without children problem against question country million working another
    business really number system program javascript typescript react component function return export import default
    string boolean promise interface deploy branch commit merge request review server client docker frontend backend
    database migration webpack config hello world thanks please meeting tomorrow yesterday weekend project manager
    design product release feature testing support customer account payment order booking travel ticket flight hotel
    """.split(whereSeparator: \.isWhitespace).map(String.init)
let russian = """
    привет спасибо пожалуйста сегодня завтра вчера человек работа компания проблема вопрос решение задача команда
    встреча сервер клиент запрос ответ ошибка версия релиз ветка коммит проект продукт пользователь разработка
    тестирование документация конечно наверное хорошо отлично понятно сделать посмотреть написать проверить исправить
    обновить добавить удалить вообще кстати например действительно здравствуйте неделя выходные менеджер дизайн
    функция поддержка клиенты оплата заказ билет поезд гостиница путешествие
    """.split(whereSeparator: \.isWhitespace).map(String.init)
let keepRussian = """
    чекнуть кубер тинькоф гитлаб задеплоить пушнуть сбер графана кафка лодаш смерджить зарелизить фича бэклог
    бэкенд фронтенд кодревью апрув апрувнуть спринт тимлид дейли созвон митап хакатон лендинг прод стейджинг
    деплоить редис постгрес кликхаус юзер юзать гуглить загуглить пингануть пофиксить заапрувить ревьюер джун
    мидл сеньор техлид продакт оффер онбординг ретро груминг мержить ребейз хотфикс багфикс тикет таска эпик
    канбан жира конфлюенс слак телега вотсап зумить яндекс авито озон туту ржд аэрофлот сапсан ласточка
    Москва Питер Казань Сочи Вася Петя Маша Андрей
    """.split(whereSeparator: \.isWhitespace).map(String.init)
let keepEnglish = """
    kubectl nginx figma vite tutu ozon avito yandex jira grafana lodash redux vercel webpack eslint prettier nextjs
    nuxt svelte tailwind postgres clickhouse mongodb redis kafka rabbitmq grpc protobuf graphql apollo axios zustand
    mobx vitest jest cypress playwright storybook sentry datadog kibana terraform ansible helm argocd gitlab github
    bitbucket openshift docker podman kubernetes minikube homebrew npm pnpm yarn deno vue angular rxjs kotlin gradle
    """.split(whereSeparator: \.isWhitespace).map(String.init)

MainActor.assumeIsolated {
    let layouts = KeyboardLayouts()
    guard let ru = layouts.layout(language: "ru"), let en = layouts.layout(language: "en") else {
        print("Russian and English layouts are required"); exit(1)
    }
    let detector = LanguageDetector()

    @MainActor func strokes(_ word: String, _ layout: KeyboardLayout) -> [KeyStroke] { word.map { layout.strokesByCharacter[$0]! } }
    @MainActor func switchesMidWord(_ keys: [KeyStroke], from: KeyboardLayout, to: KeyboardLayout) -> Bool {
        (4...6).contains { length in
            length <= keys.count && detector.shouldConvertPrefix(
                typed: from.text(for: Array(keys.prefix(length))), typedLanguage: from.language,
                alternative: to.text(for: Array(keys.prefix(length))), alternativeLanguage: to.language)
        }
    }
    @MainActor func convertsOnSpace(_ keys: [KeyStroke], from: KeyboardLayout, to: KeyboardLayout) -> Bool {
        detector.shouldConvert(typed: from.text(for: keys), typedLanguage: from.language,
                               alternative: to.text(for: keys), alternativeLanguage: to.language)
    }
    var failures = 0

    // 1. Wrong layout.
    var missed: [String] = []
    var whileTyping = 0
    for (words, layout, wrong) in [(russian, ru, en), (english, en, ru)] {
        for word in words {
            let keys = strokes(word, layout)
            if switchesMidWord(keys, from: wrong, to: layout) { whileTyping += 1 }
            else if !convertsOnSpace(keys, from: wrong, to: layout) { missed.append(word) }
        }
    }
    let total = russian.count + english.count
    print("wrong layout: \(total) words, fixed while typing \(whileTyping), on space \(total - whileTyping - missed.count), missed: \(missed)")
    failures += missed.count

    // 2. Typos in the right layout: one neighbouring key in the first five letters.
    let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"].map(Array.init)
    var near: [Character: [Character]] = [:]
    for (r, row) in rows.enumerated() {
        for (i, c) in row.enumerated() {
            var keys: [Character] = []
            if i > 0 { keys.append(row[i - 1]) }
            if i < row.count - 1 { keys.append(row[i + 1]) }
            for rr in [r - 1, r + 1] where rr >= 0 && rr < rows.count {
                for j in [i - 1, i, i + 1] where j >= 0 && j < rows[rr].count { keys.append(rows[rr][j]) }
            }
            near[c] = keys
        }
    }
    var tried = 0
    var wrongSwitches: [String] = []
    for (words, layout, other) in [(english, en, ru), (russian, ru, en)] {
        for word in words where word.count >= 4 {
            let keys = strokes(word, layout)
            for position in 0..<min(5, keys.count) {
                let physical = en.character(for: keys[position])!.first!
                for neighbour in near[physical] ?? [] {
                    var typo = keys
                    typo[position] = en.strokesByCharacter[neighbour]!
                    tried += 1
                    if switchesMidWord(typo, from: layout, to: other) {
                        wrongSwitches.append("\(layout.text(for: typo))→\(other.text(for: typo))")
                    }
                }
            }
        }
    }
    print("typos in the right layout: \(tried), wrong switches while typing: \(wrongSwitches.count) \(wrongSwitches.prefix(20))")
    // A switch on a typo is undone at the end of the word, so a few are tolerable.
    if Double(wrongSwitches.count) > Double(tried) * 0.005 { failures += 1 }

    // 3. Slang, names and brands in the right layout.
    var broken: [String] = []
    for (words, layout, other) in [(keepRussian, ru, en), (keepEnglish, en, ru)] {
        for word in words {
            let keys = strokes(word, layout)
            if convertsOnSpace(keys, from: layout, to: other) { broken.append("\(word)→\(other.text(for: keys)) (space)") }
            if detector.isLikelierUnknownWord(typed: word, typedLanguage: layout.language,
                                              alternative: other.text(for: keys), alternativeLanguage: other.language) {
                broken.append("\(word)→\(other.text(for: keys)) (next word)")
            }
        }
    }
    print("slang, names, brands: \(keepRussian.count + keepEnglish.count), converted: \(broken)")
    failures += broken.count

    print(failures == 0 ? "passed" : "FAILED")
    if failures > 0 { exit(1) }
}
