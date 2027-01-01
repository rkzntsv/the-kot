/// Word lists that the spell checker can't provide: it knows whether a word exists, not how common it is.
enum CommonWords {
    /// Frequent function words. Next to text in the other language they are fixed even if they exist in their own:
    /// "шт english" → "in english", "tot" → "еще".
    static let function: [String: Set<String>] = [
        "ru": [
            "а", "в", "и", "к", "о", "с", "у", "я",
            "бы", "во", "вы", "да", "до", "её", "ее", "же", "за", "из", "им", "их", "ко", "ли", "мы", "на", "не",
            "ни", "но", "ну", "об", "он", "от", "по", "со", "то", "ты", "уж",
            "без", "был", "вам", "вас", "вот", "все", "всё", "где", "год", "два", "для", "его", "ему", "ещё", "еще",
            "как", "кто", "мне", "мой", "моя", "нам", "нас", "нет", "них", "она", "они", "оно", "под", "при", "про",
            "раз", "сам", "так", "там", "тем", "тот", "три", "тут", "уже", "чем", "что", "это",
        ],
        "en": [
            "a", "i",
            "am", "an", "as", "at", "be", "by", "do", "go", "he", "if", "in", "is", "it", "me", "my", "no", "of",
            "oh", "ok", "on", "or", "so", "to", "up", "us", "we",
            "all", "and", "any", "are", "but", "can", "did", "for", "get", "got", "had", "has", "her", "him", "his",
            "how", "its", "let", "may", "new", "not", "now", "off", "old", "one", "our", "out", "own", "say", "see",
            "she", "the", "too", "two", "use", "was", "way", "who", "why", "yes", "yet", "you",
        ],
    ]

    /// Common words of 2–3 letters. The spell checker accepts almost any 2–3 letters as an abbreviation
    /// ("np", "ha", "cvc") or a rare word form ("сеч", "дут"), so a short word is converted only into one of these.
    static let short: [String: Set<String>] = [
        "ru": function["ru"]!.union([
            "ой", "ах", "ох", "эх", "эй", "ха", "хм", "фу", "ок", "ага", "угу", "ура", "вау", "лол", "кек", "оке",
            "вон", "над", "вне", "или", "ибо", "зря", "еле", "мол", "чей", "чья", "эта", "эти", "тех", "той", "том",
            "ней", "нее", "неё", "ним", "мои", "моё", "мое", "кем", "чём", "вся", "сей",
            "дом", "кот", "сын", "лес", "мир", "час", "сад", "суп", "чай", "сок", "сон", "нос", "рот", "лоб", "зуб",
            "лук", "мяч", "бег", "бой", "вид", "вес", "газ", "дым", "жук", "зал", "код", "лёд", "лед", "мёд", "мед",
            "мел", "низ", "пар", "пол", "пот", "рак", "рис", "ряд", "сыр", "ток", "тон", "топ", "тип", "фон", "хор",
            "шаг", "шум", "юг", "баг", "бот", "тег", "лог", "пул", "пуш", "чат", "дно", "шея",
            "дал", "дай", "ем", "ест", "ешь", "жду", "иди", "иду", "мог", "пью", "пил", "пей", "жил", "шёл", "шел",
            "сел", "ел", "спи", "пой", "мой", "рад", "жаль", "мал", "нов", "всю", "кэш", "кеш",
            // Units and abbreviations written after numbers.
            "кг", "км", "см", "мм", "мл", "гб", "мб", "кб", "тб", "шт", "руб", "тыс", "млн", "млрд", "мин", "сек",
        ]),
        "en": function["en"]!.union([
            "hi", "hey", "bye", "yep", "nah", "wow", "lol", "omg", "btw", "thx", "pls", "plz", "idk", "imo", "tbh",
            "app", "add", "age", "ago", "air", "art", "ask", "bad", "bag", "bed", "big", "bit", "box", "boy", "bug",
            "bus", "buy", "car", "cat", "cup", "cut", "day", "die", "dog", "dry", "due", "ear", "eat", "egg", "end",
            "eye", "far", "fee", "few", "fix", "fly", "fun", "gas", "guy", "hat", "hit", "hot", "ice", "job", "key",
            "kid", "law", "lay", "leg", "lie", "lot", "low", "man", "map", "max", "men", "min", "mix", "mom", "net",
            "odd", "oil", "pay", "pen", "per", "pet", "pie", "pin", "pop", "pot", "put", "ran", "raw", "red", "row",
            "run", "sad", "sat", "sea", "set", "sir", "sit", "six", "sky", "son", "sum", "sun", "tax", "tea", "ten",
            "tie", "tip", "top", "toy", "try", "war", "web", "wet", "win", "won", "zip", "bot", "log", "tag", "dev",
            // Work terms often typed between Russian words.
            "git", "pdf", "api", "url", "css", "sql", "npm", "jsx", "tsx", "ssh", "vpn", "ide", "cli", "sdk", "aws",
            "ios", "mac", "pc", "ui", "ux", "qa", "ci", "pr", "mr", "dns", "ip", "vm", "db", "js", "ts", "py", "k8s",
            "ru", "en", "uk", "eu", "id", "hr", "pm",
        ]),
    ]

    /// Well-known acronyms. A short ALL-CAPS word is an acronym, so it is converted only into a known one
    /// and only if it isn't a known one itself: "КГ" → "RU", "ЩЛ" → "OK", but "РФ" and "API" stay.
    static let acronyms: [String: Set<String>] = [
        "ru": [
            "РФ", "ТЗ", "МВД", "ФСБ", "ИП", "ООО", "ОАО", "ЗАО", "АО", "МГУ", "РЖД", "ЖКХ", "ИНН", "НДС", "ЗП", "ДР",
            "ПК", "ОС", "БД", "ЛС", "СМС", "ВК", "США", "ЧП", "ПО", "ЕС", "ООН", "ГИБДД", "ДТП", "ВУЗ", "СНГ", "КПД",
            "МСК", "СПБ", "ЦБ", "МФЦ", "ФНС", "ПФР", "НГ", "ОК",
        ],
        "en": [
            "RU", "EN", "US", "UK", "EU", "OK", "ID", "IT", "HR", "PM", "PR", "MR", "QA", "UI", "UX", "CI", "CD",
            "API", "URL", "SQL", "CSS", "PDF", "AWS", "IOS", "VPN", "SSH", "DNS", "IP", "VM", "DB", "JS", "TS", "PC",
            "CEO", "CTO", "FAQ", "ASAP", "FYI", "ETA", "KPI", "OKR", "MVP", "SDK", "CLI", "IDE", "NPM", "TBD", "WIP",
            "AI", "ML", "GPT", "LLM", "USB", "RAM", "CPU", "GPU", "SSD", "HD", "TV", "PS", "BTW", "IMO", "LOL",
        ],
    ]

    /// Units written right after a number: "32px", "5G", "10кг".
    static let units: [String: Set<String>] = [
        "en": ["px", "pt", "em", "rem", "vh", "vw", "dp", "ms", "s", "g", "k", "m", "kb", "mb", "gb", "tb",
               "hz", "khz", "mhz", "ghz", "fps", "mp", "x", "p",
               // Not converted either: "3d" ≠ "3в", "1st" ≠ "1ые", "100h" ≠ "100р".
               "d", "l", "c", "r", "h", "w", "t", "b", "st", "nd", "rd", "th"],
        "ru": ["к", "м", "г", "т", "л", "р", "ч", "с", "в", "д", "кг", "км", "см", "мм", "мл", "кб", "мб", "гб", "тб",
               "шт", "руб", "мин", "сек", "млн", "млрд", "тыс", "гц", "кв", "лет", "го", "й", "х"],
    ]

    /// Real words and abbreviations that look like a word typed in the other layout but are written as is.
    /// Never converted: "ctx" ≠ "сеч", "next" ≠ "туче", "рук" ≠ "her", "щя" ≠ "oz".
    static let keepAsIs: Set<String> = [
        // English words and dev abbreviations common in Russian chats.
        "vs", "ns", "next", "key", "put", "net", "pet", "pub", "entity", "fire", "rent", "lens", "gene", "geo",
        "here", "able", "by", "of", "ex", "re", "de", "eu", "el", "aa", "rex", "dev",
        "ctx", "dst", "len", "jq", "buf", "dep", "deps", "rb", "tls",
        // Look like Russian units typed in English: "cv" ≠ "см", "vk" ≠ "мл", "ctr" ≠ "сек".
        "cv", "vk", "ctr",
        // Russian words and slang.
        "рук", "ру", "ин", "ща", "щя", "гы", "ша",
        // Names that are rare words in the other layout: "туту" is "nene".
        "туту",
    ]

    /// Words the spell checker doesn't know, but which are common in work chats. They count as real words,
    /// so "пшерги" becomes "github" the first time, without teaching it with Option.
    static let known: [String: Set<String>] = [
        "en": [
            "github", "gitlab", "bitbucket", "jira", "confluence", "slack", "figma", "miro", "notion", "trello",
            "kubectl", "kubernetes", "nginx", "docker", "dockerfile", "postgres", "postgresql", "mysql", "redis",
            "kafka", "rabbitmq", "clickhouse", "mongodb", "elasticsearch", "grafana", "kibana", "sentry",
            "prometheus", "terraform", "ansible", "helm", "argocd", "jenkins", "teamcity", "openshift",
            "webpack", "vite", "eslint", "prettier", "typescript", "javascript", "nodejs", "npm", "pnpm", "yarn",
            "react", "redux", "nextjs", "vue", "nuxt", "svelte", "angular", "tailwind", "storybook", "jest",
            "vitest", "cypress", "playwright", "graphql", "grpc", "protobuf", "json", "yaml", "frontend",
            "backend", "fullstack", "devops", "localhost", "middleware", "repo", "monorepo", "codebase",
            "linter", "changelog", "hotfix", "bugfix", "pipeline", "deploy", "rollback", "chatgpt", "openai",
            "claude", "copilot", "cursor", "vscode", "xcode", "iphone", "macbook", "macos", "ios", "android",
            "youtube", "telegram", "whatsapp", "zoom", "gmail", "google", "yandex",
        ],
        "ru": [
            "гитхаб", "гитлаб", "жира", "конфлюенс", "слак", "фигма", "миро", "кубер", "кубернетес", "докер",
            "постгрес", "редис", "кафка", "кликхаус", "графана", "дженкинс", "деплой", "задеплоить", "деплоить",
            "релизнуть", "смержить", "смерджить", "мержить", "ребейз", "пулреквест", "фронтенд", "бэкенд",
            "фронт", "бэк", "фича", "фичи", "фичу", "баг", "баги", "багфикс", "хотфикс", "прод", "продакшн",
            "стейджинг", "тикет", "таска", "таски", "таску", "спринт", "дейли", "созвон", "созвонимся",
            "апрув", "апрувнуть", "ревью", "ревьюер", "ретро", "груминг", "бэклог", "тимлид", "техлид",
            "джун", "мидл", "сеньор", "онбординг", "юзер", "юзеры", "лендинг", "пофиксить", "зафиксить",
            "пингануть", "чекнуть", "гуглить", "загуглить", "телега", "ютуб", "яндекс", "авито", "озон",
        ],
    ]
}
