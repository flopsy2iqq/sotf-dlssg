<div align="center">

<img src="docs/logo/sotf-dlssg-banner.png" alt="sotf-dlssg: генерация кадров DLSS для Sons Of The Forest" width="100%">

[![English](https://img.shields.io/badge/English-1F1F24?style=for-the-badge)](README.md) [![Русский](https://img.shields.io/badge/Русский-1F1F24?style=for-the-badge)](README.ru.md) [![Установка](https://img.shields.io/badge/Установка-F26A14?style=for-the-badge&logo=windows&logoColor=white)](docs/INSTALL.ru.md) [![Поддержать на Ko-fi](https://img.shields.io/badge/Поддержать-Ko--fi-FF5E5B?style=for-the-badge&logo=ko-fi&logoColor=white)](https://ko-fi.com/flopsy2iq) [![Поддержать на Patreon](https://img.shields.io/badge/Patreon-FF424D?style=for-the-badge&logo=patreon&logoColor=white)](https://www.patreon.com/c/flopsy2iq)

[![Release](https://img.shields.io/github/v/release/flopsy2iqq/sotf-dlssg?color=F26A14)](https://github.com/flopsy2iqq/sotf-dlssg/releases/latest) [![Downloads](https://img.shields.io/github/downloads/flopsy2iqq/sotf-dlssg/total?color=F26A14)](https://github.com/flopsy2iqq/sotf-dlssg/releases) [![Build](https://github.com/flopsy2iqq/sotf-dlssg/actions/workflows/build.yml/badge.svg)](https://github.com/flopsy2iqq/sotf-dlssg/actions/workflows/build.yml) ![NVIDIA RTX 20 | 30 | 40 | 50](https://img.shields.io/badge/NVIDIA-RTX%2020%20%7C%2030%20%7C%2040%20%7C%2050-76B900?logo=nvidia&logoColor=white) [![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE)

Генерация кадров NVIDIA DLSS Frame Generation (DLSS-G 2X, 3X и 4X) для **Sons Of The Forest**.

</div>

> [!NOTE]
> **Вышел первый релиз.** Мод проверен в игре на двух ПК, оба в 1920x1080 (26.12.2026). RTX 3080, DLSS «Качество»: в режиме 3X из 76 настоящих кадров в секунду получилось 228. Ноутбук Acer Nitro 5 с RTX 3050 Ti (4 ГБ), DLSS «Производительность»: в 4X примерно из 32 кадров получилось 130, в 2X примерно из 31 получилось 62. RTX 20, 40 и 50 в этой игре ещё не проверены: если у вас такая карта, [напишите, что получилось](https://github.com/flopsy2iqq/sotf-dlssg/issues/new).

В Sons Of The Forest есть апскейлинг DLSS, но нет генерации кадров. Игра рисует через DirectX 11, а DLSS Frame Generation работает только в DirectX 12 и Vulkan. sotf-dlssg соединяет одно с другим:

- Игра по-прежнему рисует через DirectX 11.
- Каждый готовый кадр выводится через цепочку обмена DirectX 12, созданную через NVIDIA Streamline, и DLSS-G вставляет между настоящими кадрами один, два или три сгенерированных.
- Глубину и векторы движения мод берёт из апскейлинга DLSS, который игра и так выполняет.
- Это одна DLL и одна папка. Загрузчик модов не нужен, а RedLoader и его моды остаются как есть.

**Того же автора:** [SOTF Complete](https://flopsy2iqq.github.io/sotf-complete/ru/), большой бесплатный мод для Sons Of The Forest: свет, погода, звук, строительство, интерфейс и скорость. Он работает рядом с sotf-dlssg, и ни один не требует другого.

## Какие видеокарты подходят

| Видеокарта | 2X | 3X и 4X | Что добавляет установщик |
|---|---|---|---|
| **RTX 50** | поддержка NVIDIA | поддержка NVIDIA | больше ничего |
| **RTX 40** | поддержка NVIDIA | через [MFG-Unlocker](#rtx-40-и-mfg-unlocker) (неофициально) | MFG-Unlocker |
| **RTX 30** и RTX 2050 | через [dlssg_for_sm86](#rtx-20-и-30-и-dlssg_for_sm86) (неофициально) | так же | dlssg_for_sm86 |
| **RTX 20** | через [dlssg_for_sm86](#rtx-20-и-30-и-dlssg_for_sm86) (неофициально, экспериментально) | так же | dlssg_for_sm86 |
| GTX, MX, T-серия, AMD, Intel | нет | нет | на них DLSS не работает |

Ноутбучные карты тоже подходят. Установщик сам определит вашу карту и скачает нужные файлы.

## Что нужно

- **Sons Of The Forest** из Steam, где в настройках графики **Динамическое разрешение** стоит на **DLSS**. Режим качества любой: из DLSS генерация берёт глубину и векторы движения.
- **Windows 10 версии 2004 или новее либо Windows 11** с включённым планированием графического процессора с аппаратным ускорением: Параметры > Система > Дисплей > Графика > Изменить настройки графики по умолчанию.
- **Свежий драйвер NVIDIA.** Для RTX 20 и RTX 30 нужен R580 или новее.
- **Интернет при первой установке.** Установщик скачивает NVIDIA Streamline (276 МБ), на RTX 20 и 30 ещё dlssg_for_sm86 (около 30 МБ), на RTX 40 ещё MFG-Unlocker (около 3 МБ): каждый файл у его автора, с проверкой хешей. В архив этого проекта они не входят.

## Установка

1. Закройте игру.
2. Скачайте `sotf-dlssg-<версия>.zip` из [последнего релиза](https://github.com/flopsy2iqq/sotf-dlssg/releases/latest) и распакуйте (правой кнопкой, **Извлечь всё**).
3. Дважды щёлкните **`install.bat`** и подтвердите папку игры в открывшемся окне.
4. Запустите игру, в настройках графики поставьте **Динамическое разрешение** на **DLSS**, нажмите **Применить** и играйте.

По шагам, со всеми вопросами установщика: **[docs/INSTALL.ru.md](docs/INSTALL.ru.md)**.

Чтобы обновить мод, запустите `install.bat` новой версии: настройки сохранятся. Чтобы удалить, дважды щёлкните `uninstall.bat` в папке `<игра>\sotf-dlssg`: папка игры станет такой, какой была.

## В игре

- **Настройка:** строка **Frame Generation** на странице графики, под DLSS: Off, 2X, 3X или 4X. Предлагается только то, что умеет ваша карта. Применяется сразу.
- **Горячая клавиша:** **Ctrl+F10** включает и выключает генерацию во время игры.
- **В меню**, пока виден курсор, кадры не генерируются.
- **Файл:** в `<игра>\sotf-dlssg\sotf-dlssg.ini` лежат те же настройки и горячая клавиша.

Счётчик кадров самой игры считает только настоящие кадры. Сколько кадров доходит до экрана, показывает оверлей NVIDIA (Alt+R).

## Кооператив

Мод ставит только тот игрок, который хочет больше кадров. sotf-dlssg меняет картинку на вашем ПК: он ничего не отправляет по сети, не трогает игровой процесс и сохранения, а хосту и другим игрокам ничего ставить не нужно. На выделенном сервере ему делать нечего, и установщик такую папку не примет.

## Если что-то не так

- **Генерация не включается:** посмотрите на текст рядом со строкой **Frame Generation**, там написана причина. Чаще всего игра не использует DLSS или выключено планирование графического процессора с аппаратным ускорением. DLSS в игре включает строка **Динамическое разрешение** (по-английски **Dynamic Resolution**), а строка **DLSS** выбирает только режим качества. Изменения действуют после кнопки **Применить**.
- **`install.bat` пишет, что в папке игры лежит `dxgi.dll` другой программы:** обычно это ReShade. sotf-dlssg нужно это имя файла, а чужие файлы он никогда не заменяет. Что делать, написано в сообщении.
- **RTX 40 и 50, NVIDIA Smooth Motion:** собственная генерация кадров драйвера не может работать вместе с DLSS-G. Запустите `install.bat` ещё раз и согласитесь, когда он предложит выключить Smooth Motion для этой игры. Программа удаления вернёт настройку.
- **Не удалась загрузка:** установщик назовёт адрес и файл. Скачайте его в браузере, положите рядом с `install.bat` и снова запустите `install.bat`.
- **Игра не запускается:** сначала дважды щёлкните `<игра>\sotf-dlssg\collect-logs.bat`, затем `uninstall.bat`.
- **После обновления игры** генерация может сама выключиться до обновления sotf-dlssg. Игра при этом работает как обычно.

**Сообщить о проблеме:** закройте игру, дважды щёлкните `<игра>\sotf-dlssg\collect-logs.bat` и приложите zip, который появится на рабочем столе, к [новому issue](https://github.com/flopsy2iqq/sotf-dlssg/issues/new). Из журнала и настроек самой игры в zip попадают только строки о графике. Названий серверов, Steam ID, чата и имени пользователя Windows в нём нет.

## Ограничения

- Генерации нужен DLSS самой игры. С FSR или без апскейлинга нет векторов движения.
- Движение становится плавнее, но сама игра не быстрее: управление отзывается со скоростью настоящих кадров. Лучше всего, когда игра и сама выдаёт примерно 40-60 кадров.
- Генерация отнимает время у видеокарты, и слабой карте это заметно. На ноутбуке с RTX 3050 Ti число настоящих кадров упало примерно с 50-60 до 30, поэтому 2X там почти ничего не дал, а 4X дал намного больше. На RTX 3080 оно упало самое большее примерно на десятую часть.
- Нужна видеопамять. Если свободной мало, генерация ждёт, и в логе об этом написано.
- Монопольный полноэкранный режим, вывод HDR и моды для VR не поддерживаются. В настройках экрана игры выберите **полноэкранный режим**: в этой игре это окно без рамки на весь экран. В **оконном** режиме у окна есть рамка.
- ReShade под именем `dxgi.dll` рядом с модом работать не может, см. [Если что-то не так](#если-что-то-не-так).

## RTX 20 и 30 и dlssg_for_sm86

NVIDIA разрешает DLSS Frame Generation только на RTX 40 и новее. [dlssg_for_sm86](https://github.com/sdli1995/dlssg_for_sm86) от sdli1995, с работой Coldwood1026 для RTX 20, снимает этот запрет.

- sotf-dlssg его не содержит и не меняет. На этих картах установщик скачивает из репозитория автора два файла закреплённого релиза 0.3.5, проверяет их хеши и кладёт в `<игра>\sotf-dlssg\spoof`.
- В том репозитории нет файла LICENSE. В его README сказано, что исходный код под GPLv3, но сам код не опубликован. Внутри лежит `nvngx_dlssg.dll` от NVIDIA, лицензия на который не менялась.
- Его использование обходит техническое ограничение, что запрещает пункт 4.d лицензии NVIDIA RTX SDKs для её лицензиатов.

Решать вам: `install.bat -NoSpoof` ставит мод без него и удаляет поставленный раньше. Генерация на RTX 20 и RTX 30 тогда не работает.

## RTX 40 и MFG-Unlocker

На RTX 40 NVIDIA разрешает 2X, а 3X и 4X только на RTX 50. [MFG-Unlocker](https://github.com/dashdogy/MFG-Unlocker) от dashdogy снимает это ограничение.

- sotf-dlssg его не содержит и не меняет. На ПК, где все карты NVIDIA серии RTX 40, установщик скачивает закреплённый релиз 1.5.0-hotfix.1 с GitHub автора, проверяет хеши и кладёт в `<игра>\sotf-dlssg\mfg`. Если не получилось, всё остальное ставится, и остаётся 2X.
- Его код под лицензией MIT. В нём есть и данные, полученные из Intel XeSS, на них остаются условия Intel. Это не проект NVIDIA.
- Он правит код DLSS-G от NVIDIA в памяти, а не на диске. Снятие ограничения обходит техническое ограничение, что запрещает пункт 4.d лицензии NVIDIA RTX SDKs для её лицензиатов.
- У него есть своё меню (Backspace). Оставьте в нём "Follow game", чтобы решала настройка в игре.

Решать вам: `install.bat -NoMfgUnlocker` ставит мод без него и удаляет поставленный раньше.

## Сборка из исходников

Нужны Visual Studio 2022 Build Tools (MSVC), Windows 10 или 11 SDK и CMake.

```
powershell -NoProfile -ExecutionPolicy Bypass -File tools\fetch-deps.ps1
cmake -S . -B build -G "Visual Studio 17 2022" -A x64
cmake --build build --config Release
powershell -NoProfile -ExecutionPolicy Bypass -File tools\test-dev-scripts.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tools\make-package.ps1
```

`fetch-deps.ps1` кладёт закреплённые Streamline SDK и заголовки NVAPI в `deps\`, эту папку git не хранит. Готовый zip появится в `build\package`.

Каждый zip релиза собирает GitHub Actions из этого репозитория, и у него есть подтверждение происхождения сборки. Проверить скачанный файл через GitHub CLI: `gh attestation verify sotf-dlssg-<версия>.zip --repo flopsy2iqq/sotf-dlssg`.

## Благодарности

- [NVIDIA Streamline](https://github.com/NVIDIA-RTX/Streamline): SDK, который даёт DLSS Frame Generation и Reflex.
- [dlssg_for_sm86](https://github.com/sdli1995/dlssg_for_sm86) от sdli1995, с работой Coldwood1026: DLSS-G на RTX 20 и RTX 30.
- [MFG-Unlocker](https://github.com/dashdogy/MFG-Unlocker) от dashdogy: 3X и 4X на RTX 40.
- [dlss5-bridge](https://github.com/NIGos/dlss5-bridge) от NIGos (MIT): способ перехвата вызова DLSS в игре.
- [open-shaders](https://github.com/alandtse/open-shaders) и [Community Shaders](https://github.com/doodlum/skyrim-community-shaders): схема «игра на DirectX 11, цепочка обмена Streamline на DirectX 12».
- [ac-dlssg](https://github.com/flopsy2iqq/ac-dlssg), мод того же автора для Assetto Corsa, из которого вырос этот проект.

## Поддержать автора

sotf-dlssg бесплатный, и все функции останутся бесплатными. Если хотите сказать спасибо, можно [угостить автора кофе на Ko-fi](https://ko-fi.com/flopsy2iq) или [подписаться на Patreon](https://www.patreon.com/c/flopsy2iq). Это по желанию.

## Лицензия

GPL-3.0 с исключениями из [EXCEPTIONS.md](EXCEPTIONS.md). См. [LICENSE](LICENSE) и [THIRD_PARTY_NOTICES.txt](THIRD_PARTY_NOTICES.txt).

sotf-dlssg — неофициальный фанатский проект. Он не связан с Endnight Games и NVIDIA, не одобрен и не поддерживается ими. Sons Of The Forest — товарный знак своего владельца; NVIDIA, GeForce RTX и DLSS — товарные знаки NVIDIA Corporation. Файлов игры и файлов NVIDIA в этом репозитории нет.
