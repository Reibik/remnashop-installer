# Remnashop Installer

![Release v0.0.2](https://img.shields.io/badge/release-v0.0.2-0e817e)
![Ubuntu 24.04 LTS](https://img.shields.io/badge/Ubuntu-24.04%20LTS-E95420)
![Runtime](https://img.shields.io/badge/runtime-Docker%20Compose-2496ED)
[![Installer checks](https://github.com/Reibik/remnashop-installer/actions/workflows/checks.yml/badge.svg)](https://github.com/Reibik/remnashop-installer/actions/workflows/checks.yml)

[Сайт установщика](https://reibik.github.io/remnashop-installer/) · [Документация](https://reibik.github.io/remnashop-installer/docs/overview/introduction/)

Установщик разворачивает Remnashop с Telegram-ботом и веб-кабинетом, подключает магазин к действующей Remnawave и помогает настроить HTTPS. Стабильная версия установщика — **0.0.2**, версии образов для новой установки — **1.1.0**.

![Меню Remnashop Installer с панелью версий](docs/menu-preview.png)

Цифры **1–9** открывают действия в том же окне, **0** закрывает установщик. Общая панель показывает версии установщика, Remnashop и кабинета, канал и результат фоновой проверки. Экран действия сохраняет панель сверху и прокручивает вывод под ней, если высоты окна достаточно. На узком экране сведения о версиях выводятся под заголовком. Для проверки обнаружения без изменений используйте `sudo bash install.sh --detect`.

![Экран обновления с общей панелью состояния](docs/action-preview.png)

## Быстрый старт

**Понадобятся** Ubuntu 24.04 LTS, доступ sudo, работающая панель Remnawave 3.x, два домена, API-токен панели и её секрет вебхука. Установщик проверяет DNS, порты 80/443, диск и память. Для долгой работы ориентируйтесь на [требования Remnashop](https://remnashop.dev/docs/getting-started/requirements/).

### С выбором канала

```bash
git clone https://github.com/Reibik/remnashop-installer.git
cd remnashop-installer
sudo bash install.sh
```

Для выбора канала нужны `git`, `curl` и `python3`. В первый раз выберите **Release** (стабильный, по умолчанию) или **Pre-release** (из ветки `dev`). Скрипт загружает архив опубликованного тега, проверяет его SHA-256 и сохраняет канал в `/opt/remnashop-installer/channel`.

Пункт **9 → 2** переключает установщик на Release, а **9 → 3** выбирает Pre-release. Если сейчас установлен v0.0.1, откройте пункт **9**, чтобы обновиться до v0.0.2. Если установлен один из кандидатов v0.0.2, выберите **9 → 2**.

### С конкретным стабильным релизом

```bash
release=v0.0.2
asset="remnashop-installer-$release.tar.gz"
base="https://github.com/Reibik/remnashop-installer/releases/download/$release"
mkdir -p remnashop-installer && cd remnashop-installer
curl -fLO "$base/$asset"
curl -fLO "$base/$asset.sha256"
sha256sum -c "$asset.sha256" && tar -xzf "$asset" && sudo bash install.sh
```

При первом запуске выберите **Release**, чтобы использовать стабильный выпуск.

Команда `bash install.sh --check` проверяет хост и ничего на нём не меняет. Команда `bash install.sh --preview` показывает меню. После установки оно доступно через `sudo remnashop-installer`.

### 1. Подключите панель

В пункте **1** укажите домены магазина и кабинета. Для панели на отдельном VPS введите HTTPS-домен без схемы. Для локальной панели можно выбрать Docker-сеть `remnawave-network` с контейнером `remnawave`. Для eGames с cookie выбирайте HTTPS-режим и введите cookie, когда мастер её запросит.

В Remnawave создайте отдельный API-токен в **Settings → API Tokens**. Ввод токена, cookie и `WEBHOOK_SECRET_HEADER` скрывается в терминале. Проверьте успешный ответ API в мастере. При подключении другой панели сначала сверьте выданные подписки и UUID групп в тарифах. Смена адреса и токена не переносит данные между панелями.

### 2. Выберите HTTPS

| Режим | Что делает установщик |
| --- | --- |
| **Caddy** | Устанавливает Caddy на чистом хосте и настраивает автоматические сертификаты. |
| **Nginx + Certbot** | Добавляет виртуальные хосты, выпускает сертификат через HTTP-01 и настраивает перечитывание сертификата после продления. |
| **Существующий прокси** | Сохраняет примеры в `/opt/remnashop-installer/proxy-examples`. Примените их для вашего Caddy, Nginx, eGames или перенесите маршруты в Traefik. |

Для автоматического выпуска сертификата оба домена должны быть доступны на этом прокси, включая IPv6 при наличии AAAA-записи. Режимы Caddy/Nginx рассчитаны на чистый сервер или ранее созданную самим установщиком конфигурацию. При занятых портах используйте существующий прокси.

| Домен и путь | Прокси на хосте | Прокси в общей Docker-сети |
| --- | --- | --- |
| Магазин, `/api/v1/telegram` | `127.0.0.1:5001` | `remnashop-telegram:5001` |
| Магазин, остальное | `127.0.0.1:5000` | `remnashop:5000` |
| Кабинет | `127.0.0.1:5010` | `remnashop-cabinet:80` |

Закройте публичный `/api/v1/auth/bootstrap` и `/metrics` в ручном режиме. Для контейнерного прокси используйте ту же Docker-сеть, либо хостовые порты при `network_mode: host`. Проверьте существующие правила eGames, сертификаты и заголовки прокси перед перечитыванием конфигурации. Для Cloudflare с проксированием настройте доверенные адреса по [инструкции Remnashop](https://remnashop.dev/docs/reverse-proxy/cloudflare/).

### 3. Создайте владельца и подключите бота

```bash
sudo remnashop-installer --owner
```

Команда создаёт владельца через локальный API. Пароль должен содержать от 24 символов, включая прописную и строчную латинскую букву и цифру. Откройте домен магазина, войдите и сохраните токен BotFather в **Settings → Telegram bot**, затем нажмите **Restart**. Для Mini App укажите HTTPS-адрес кабинета в BotFather.

На сервере Remnawave добавьте `https://ВАШ-ДОМЕН-МАГАЗИНА/api/v1/remnawave` в `WEBHOOK_URL` и включите `WEBHOOK_ENABLED=true`. Сохраните имеющиеся URL, перечисляя их через запятую без пробелов. Секрет должен совпадать с переданным установщику. Примените конфигурацию панели и проверьте состояние через пункт **5**. [Вебхуки Remnawave](https://docs.rw/features/webhooks/)

## Обслуживание

- **Кабинет для существующего магазина** — пункт **2** использует существующую конфигурацию магазина. Для Compose на нестандартных путях нужны доступные метки его контейнеров. Без Docker установщик ищет Compose в `/opt/remnashop` и `/opt/remnashop/cabinet`. Проверки HTTP по-прежнему рассчитаны на стандартные локальные порты.
- **Диагностика** — пункты **5–7** показывают контейнеры, проверяют HTTPS и зарегистрированный Telegram-вебхук, открывают логи и перезапускают только сервисы магазина и кабинета.
- **Резервная копия** — пункт **8** сохраняет дамп PostgreSQL, медиа, Compose и `.env` вместе с ключом шифрования в `/opt/remnashop-installer/backups`. Копия содержит секреты. Храните её в защищённом месте. Для восстановления на новом сервере сверяйте `SHA256SUMS`. В dev-версии `paths.tsv` внутри архива конфигурации указывает исходные пути и порядок файлов Compose. Восстановите конфигурацию с исходным ключом, загрузите дамп в пустую БД через `pg_restore` и верните медиа в том магазина.
- **Обновление установщика** — пункт **9** скачивает версию выбранного канала из GitHub Releases, сверяет SHA-256 и сохраняет ссылку на предыдущий скрипт в `/opt/remnashop-installer/previous-installer`. Версии образов и база приложения при этом остаются прежними.

## Проверки и область поддержки

```bash
bash tests/smoke.sh
# На выделенном Linux-хосте без других Remnashop-контейнеров:
bash tests/docker-integration.sh
```

Docker-тест проверяет пакеты Compose, API с тестовой панелью, первый вход, резервное копирование и HTTPS-маршруты обоих прокси с тестовыми сертификатами. Для Let's Encrypt проверьте выпуск на своих доменах. Сравнение UUID и интеграция с кастомным прокси выполняются администратором до переключения рабочих клиентов.

Источники: [Remnashop](https://remnashop.dev/docs/getting-started/installation/), [Cabinet](https://remnashop.dev/docs/getting-started/web-cabinet/), [схема прокси](https://remnashop.dev/docs/reverse-proxy/). Лицензия заимствованного Compose-шаблона находится в [licenses/remnashop-MIT.txt](licenses/remnashop-MIT.txt).
