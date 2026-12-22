// All words on the site. `ru` and `en` hold the same keys.
// In the demo, files fall in the order listed. Large files that stay go first, so they end up on the floor.
const repo = 'https://github.com/KoraVex/CliCla';

export const ru = {
  lang: 'ru', home: './', assets: '../assets/', root: '../', other: '../', otherName: 'EN', otherLang: 'en', otherLabel: 'Switch to English', repo,
  title: 'CliCla: что занимает место на Mac и что можно удалить',
  description: 'CliCla показывает, чем занят диск Mac, раскладывает найденное на безопасное, спорное и личное и удаляет только с вашего согласия. Для Mac с Apple silicon и macOS 14 и новее.',
  skip: 'К содержанию',
  nav: { label: 'Разделы сайта', piles: 'Что удаляет', tools: 'Инструменты', privacy: 'Приватность', install: 'Установить' },
  hero: {
    full: ['Нет', 'места'], free: ['Есть', 'место'],
    lead: 'CliCla показывает, чем занят диск вашего Mac, и убирает лишнее. Личные файлы остаются на месте.',
    cta: 'Установить на Mac', source: 'Код на GitHub', needs: 'macOS 14 и новее, чип M1 и новее. Скачать около 2 МБ.',
    demo: 'Демонстрация с вымышленными файлами',
  },
  demo: {
    unit: 'ГБ', free: 'свободно', decimal: ',',
    scan: 'Сканировать', scanning: 'Проверяю…', clean: 'Очистить безопасное', reset: 'Забить снова',
    idle: 'Попробуйте прямо здесь: нажмите «Сканировать».',
    sorted: 'Зелёное можно удалять. Оранжевое нужно проверить. Сиреневое защищено.',
    done: 'Освободилось {n} ГБ. Спорное и личное осталось на месте.',
    refuse: { personal: '«{name}» под защитой. Удалить это здесь нельзя.', review: '«{name}» сначала нужно проверить. Само не удалится.' },
    files: [
      ['Модели Ollama', 19, 'review'], ['Кэш npm', 14, 'safe'], ['Копия iPhone', 17, 'personal'], ['Сборки Xcode', 34, 'safe'],
      ['Кэш Chrome', 10, 'safe'], ['Кэш Go', 9, 'safe'], ['Кэш Yarn', 8, 'safe'], ['Диплом', 6, 'personal'],
      ['CocoaPods', 7, 'safe'], ['Кэш Spotify', 5, 'review'], ['Кэш Claude', 5, 'safe'], ['Кэш pip', 4, 'safe'],
    ],
  },
  piles: {
    title: 'Одна куча превращается в три стопки',
    lead: 'У каждой находки написано, что это и что изменится после удаления. Больше сотни правил работают без ИИ и интернета.',
    items: [
      { id: 'safe', name: 'Безопасно', text: 'Кэши и временные файлы, которые программы создадут заново. Только их CliCla отмечает сама.', list: ['Кэши Chrome, Arc, Firefox', 'Сборки Xcode', 'Пакеты npm, Yarn, pip', 'Отчёты о сбоях'] },
      { id: 'review', name: 'На проверку', text: 'Удалить можно, но потом придётся скачивать снова. Решаете вы.', list: ['Модели Ollama и LM Studio', 'Кэш Spotify', 'Браузеры Playwright', 'Отладка старых iPhone'] },
      { id: 'personal', name: 'Личное', text: 'Показано, чтобы вы знали, куда ушло место. Удалить это в очистке нельзя.', list: ['Проекты с незавершённой работой в git', 'Резервные копии iPhone', 'Медиа из Telegram', 'Архивы сборок Xcode'] },
    ],
  },
  tools: {
    title: 'Найдите, что съело диск',
    items: [
      { id: 'map', name: 'Карта папок', text: 'Чем больше плитка, тем больше места занимает папка. Видно три уровня сразу.', alt: 'Карта папок в CliCla: самая большая плитка — «Библиотека», 71 ГБ' },
      { id: 'duplicates', name: 'Дубликаты', text: 'Одинаковые файлы и похожие фотографии. В каждой группе один файл остаётся.', alt: 'Раздел «Точные копии»: три одинаковых видео, одно с меткой «Оставить»' },
      { id: 'projects', name: 'Файлы проектов', text: 'Забытые node_modules, target и .venv. Проект, который сейчас открыт, удалить нельзя.', alt: 'Список папок сборки: у проекта, который используется, кнопка удаления отключена' },
      { id: 'models', name: 'ИИ-модели', text: 'Модели Ollama, LM Studio и Hugging Face. Каждую можно удалить отдельно.', alt: 'Список моделей ИИ с размерами от 3 до 42 ГБ' },
      { id: 'safe', name: 'Очистка', text: 'Название, путь, размер и последствия. Перед удалением CliCla попросит подтверждение.', alt: 'Раздел «Безопасно удалить» с пятью отмеченными кэшами на 31,4 ГБ' },
    ],
    moreTitle: 'Ещё в программе',
    more: [
      ['Крупные файлы', 'Самые тяжёлые и те, что давно не открывали.'],
      ['Деинсталлятор', 'Удаляет программу вместе с её данными.'],
      ['Автозагрузка', 'Показывает, что запускается вместе с Mac.'],
      ['Монитор роста', 'Предупредит, если место быстро заканчивается.'],
    ],
  },
  privacy: {
    title: 'ИИ не увидит ваших имён',
    lead: 'ИИ помогает только с папками, которые не распознали правила. Перед отправкой CliCla прячет имена, а кнопка «Что увидит ИИ» показывает точный текст запроса. Можно подключить модель на самом Mac или обойтись без ИИ.',
    label: 'Введите путь к папке', hint: 'Проверка идёт в браузере. Путь никуда не отправляется.',
    examples: 'Примеры', sees: 'ИИ получит', blocked: 'Ничего. Эта папка не отправляется.', empty: 'Введите путь, например ~/Projects/shop/node_modules',
    samples: ['~/Projects/секретный-стартап/node_modules', '~/Documents/Паспорт', '~/Library/Caches/anna@mail.example', '~/.ssh/id_ed25519'],
    rule: 'Что бы ни ответил ИИ, файл попадёт не выше стопки «На проверку». Сам он ничего не отмечает и не удаляет.',
  },
  install: {
    title: 'Установка за минуту', lead: 'Нужен Mac с чипом M1 или новее и macOS 14 или новее. Mac с Intel не подойдёт.',
    copy: 'Скопировать', copied: 'Скопировано', failed: 'Выделите и скопируйте',
    tabs: [
      { id: 'command', name: 'Одной командой', steps: ['Откройте программу «Терминал».', 'Вставьте команду и нажмите Return.', 'Откройте CliCla в папке «Программы».'], code: `curl -fsSL ${repo}/releases/latest/download/install-app.sh | bash`, note: 'Скрипт скачает последний выпуск и сверит контрольную сумму. Пароль не нужен. Этой же командой CliCla обновляется.' },
      { id: 'dmg', name: 'Скачать файл', steps: ['Скачайте файл .dmg со страницы выпуска.', 'Перетащите CliCla в папку «Программы».', 'Откройте программу и закройте предупреждение macOS.', 'Зайдите в «Системные настройки → Конфиденциальность и безопасность» и нажмите «Всё равно открыть».'], link: 'Открыть страницу выпуска', note: 'Предупреждение появляется, потому что Apple ещё не проверяла CliCla: для этого нужна платная подписка разработчика.' },
      { id: 'brew', name: 'Homebrew', steps: ['Выполните команду в «Терминале».', 'Откройте CliCla и закройте предупреждение macOS.', 'Зайдите в «Системные настройки → Конфиденциальность и безопасность» и нажмите «Всё равно открыть».'], code: 'brew install --cask KoraVex/tap/clicla', note: 'Обновление: brew upgrade --cask clicla' },
    ],
  },
  faq: {
    title: 'Частые вопросы',
    items: [
      ['Можно ли вернуть удалённое?', 'Да, если файл ушёл в Корзину и вы её не очистили. CliCla умеет вернуть объекты последней очистки. Некоторые кэши удаляются сразу и навсегда: в окне подтверждения они показаны отдельно.'],
      ['Почему после очистки места почти не прибавилось?', 'Файлы в Корзине продолжают занимать диск. Очистите Корзину, и место освободится.'],
      ['Зачем нужен полный доступ к диску?', 'Без него macOS скрывает часть папок, например кэш Safari и Корзину. CliCla работает и без доступа, но найдёт меньше.'],
      ['CliCla удаляет что-нибудь сама?', 'Нет, пока вы не попросите. По желанию можно включить расписание: оно переносит в Корзину только выбранные кэши, которыми давно не пользовались.'],
      ['Нужен ли интернет?', 'Для поиска и очистки нет. Он нужен для обновлений и для облачного ИИ, если вы его подключите.'],
    ],
  },
  end: { title: ['Место есть.', 'Просто оно занято.'], cta: 'Установить CliCla', releases: 'Все выпуски', changes: 'Что нового', issues: 'Сообщить об ошибке' },
};

export const en = {
  lang: 'en', home: './', assets: 'assets/', root: '', other: 'ru/', otherName: 'RU', otherLang: 'ru', otherLabel: 'Открыть на русском', repo,
  title: 'CliCla: see what fills your Mac and what you can remove',
  description: 'CliCla shows what fills your Mac, sorts it into safe, uncertain and personal, and removes files only when you agree. For Apple silicon Macs on macOS 14 or later.',
  skip: 'Skip to content',
  nav: { label: 'Site sections', piles: 'What it removes', tools: 'Tools', privacy: 'Privacy', install: 'Install' },
  hero: {
    full: ['No', 'space'], free: ['Free', 'space'],
    lead: 'CliCla shows what fills your Mac and clears out the junk. Your personal files stay where they are.',
    cta: 'Install on your Mac', source: 'Code on GitHub', needs: 'macOS 14 or later, M1 chip or later. About 2 MB to download.',
    demo: 'Demo with made-up files',
  },
  demo: {
    unit: 'GB', free: 'free', decimal: '.',
    scan: 'Scan', scanning: 'Scanning…', clean: 'Clean up safe items', reset: 'Fill it again',
    idle: 'Try it right here: press Scan.',
    sorted: 'Green is safe to remove. Orange needs a look. Lilac is protected.',
    done: '{n} GB freed. Uncertain and personal files stayed put.',
    refuse: { personal: '“{name}” is protected. You cannot remove it here.', review: '“{name}” needs a look first. It never goes by itself.' },
    files: [
      ['Ollama models', 19, 'review'], ['npm cache', 14, 'safe'], ['iPhone backup', 17, 'personal'], ['Xcode builds', 34, 'safe'],
      ['Chrome cache', 10, 'safe'], ['Go cache', 9, 'safe'], ['Yarn cache', 8, 'safe'], ['Thesis', 6, 'personal'],
      ['CocoaPods', 7, 'safe'], ['Spotify cache', 5, 'review'], ['Claude cache', 5, 'safe'], ['pip cache', 4, 'safe'],
    ],
  },
  piles: {
    title: 'One heap becomes three neat piles',
    lead: 'Every item says what it is and what changes once it is gone. More than a hundred rules work without AI or the internet.',
    items: [
      { id: 'safe', name: 'Safe', text: 'Caches and temporary files that apps create again. These are the only items CliCla ticks for you.', list: ['Chrome, Arc and Firefox caches', 'Xcode builds', 'npm, Yarn and pip packages', 'Crash reports'] },
      { id: 'review', name: 'Review', text: 'You can remove these, but you may have to download them again. The call is yours.', list: ['Ollama and LM Studio models', 'Spotify cache', 'Playwright browsers', 'Debug files for old iPhones'] },
      { id: 'personal', name: 'Personal', text: 'Shown so you know where the space went. Cleanup cannot remove them.', list: ['Projects with unfinished git work', 'iPhone backups', 'Telegram media', 'Xcode build archives'] },
    ],
  },
  tools: {
    title: 'Find what ate the disk',
    items: [
      { id: 'map', name: 'Folder map', text: 'The bigger the tile, the more space the folder takes. You see three levels at once.', alt: 'Folder map in CliCla: the largest tile is Library at 71 GB' },
      { id: 'duplicates', name: 'Duplicates', text: 'Identical files and similar photos. One file in every group always stays.', alt: 'Exact copies: three identical videos, one of them marked Keep' },
      { id: 'projects', name: 'Project files', text: 'Forgotten node_modules, target and .venv folders. A project you have open cannot be removed.', alt: 'Build folders list: the remove button is off for a project in use' },
      { id: 'models', name: 'AI models', text: 'Models from Ollama, LM Studio and Hugging Face. Remove them one by one.', alt: 'List of AI models from 3 to 42 GB' },
      { id: 'safe', name: 'Cleanup', text: 'Name, path, size and consequences. CliCla asks you to confirm before anything goes.', alt: 'Safe to Remove section with five ticked caches, 31.4 GB in total' },
    ],
    moreTitle: 'Also in the app',
    more: [
      ['Large files', 'The heaviest ones, and those you have not opened for a long time.'],
      ['Uninstaller', 'Removes an app together with its data.'],
      ['Startup items', 'Shows what launches along with your Mac.'],
      ['Growth monitor', 'Warns you when space is running out fast.'],
    ],
  },
  privacy: {
    title: 'AI never sees your names',
    lead: 'AI only helps with folders the rules did not recognize. CliCla hides names before sending, and the “What AI sees” button shows the exact text of the request. You can use a model on your own Mac, or no AI at all.',
    label: 'Type a folder path', hint: 'This check runs in your browser. The path is not sent anywhere.',
    examples: 'Examples', sees: 'AI receives', blocked: 'Nothing. This folder is not sent.', empty: 'Type a path, for example ~/Projects/shop/node_modules',
    samples: ['~/Projects/secret-startup/node_modules', '~/Documents/Passport', '~/Library/Caches/anna@mail.example', '~/.ssh/id_ed25519'],
    rule: 'Whatever AI answers, the file goes no higher than the Review pile. AI never ticks or removes anything itself.',
  },
  install: {
    title: 'Installed in a minute', lead: 'You need a Mac with an M1 chip or later and macOS 14 or later. Intel Macs are not supported.',
    copy: 'Copy', copied: 'Copied', failed: 'Select and copy',
    tabs: [
      { id: 'command', name: 'One command', steps: ['Open the Terminal app.', 'Paste the command and press Return.', 'Open CliCla from the Applications folder.'], code: `curl -fsSL ${repo}/releases/latest/download/install-app.sh | bash`, note: 'The script downloads the latest release and verifies its checksum. No password needed. The same command updates CliCla.' },
      { id: 'dmg', name: 'Download the file', steps: ['Download the .dmg file from the release page.', 'Drag CliCla to the Applications folder.', 'Open the app and close the macOS warning.', 'Go to System Settings → Privacy & Security and click Open Anyway.'], link: 'Open the release page', note: 'The warning appears because Apple has not checked CliCla yet: that takes a paid developer membership.' },
      { id: 'brew', name: 'Homebrew', steps: ['Run the command in Terminal.', 'Open CliCla and close the macOS warning.', 'Go to System Settings → Privacy & Security and click Open Anyway.'], code: 'brew install --cask KoraVex/tap/clicla', note: 'To update: brew upgrade --cask clicla' },
    ],
  },
  faq: {
    title: 'Common questions',
    items: [
      ['Can I get removed files back?', 'Yes, if the file went to the Trash and you have not emptied it. CliCla can restore the items from the last cleanup. Some caches are deleted at once and for good: the confirmation window lists them separately.'],
      ['Why did I gain so little space after a cleanup?', 'Files in the Trash still take up disk space. Empty the Trash to free it.'],
      ['Why does it want Full Disk Access?', 'Without it macOS hides some folders, such as the Safari cache and the Trash. CliCla works without access but finds less.'],
      ['Does CliCla ever remove things by itself?', 'Not unless you ask. You can turn on a schedule: it moves only the caches you chose to the Trash, and only after they have been idle for a while.'],
      ['Do I need the internet?', 'Not for scanning or cleaning. You need it for updates, and for cloud AI if you connect one.'],
    ],
  },
  end: { title: ['You have the space.', 'It’s just taken.'], cta: 'Install CliCla', releases: 'All releases', changes: 'What’s new', issues: 'Report a problem' },
};
