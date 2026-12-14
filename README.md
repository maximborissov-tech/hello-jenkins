# hello-jenkins: локальный стенд Jenkins + Docker + Nginx

Jenkins собирает HTTP-приложение, разворачивает его за Nginx и проверяет результат.
Всё работает локально на ПК в Docker. Облако, Registry и HTTPS не используются.

## Состав

| Путь | Назначение |
|---|---|
| `app/app.py`, `app/Dockerfile` | Приложение (Python, стандартная библиотека). `GET /` -> `Hello, ... Version: $APP_VERSION`, `GET /health` -> `ok`, остальное -> 404 |
| `nginx/default.conf`, `nginx/Dockerfile` | Nginx-прокси. Конфиг копируется в образ |
| `deploy/compose.yaml` | Тестовое окружение (проект `hello-stand`): `app` + `nginx`. Наружу только `localhost:8080` |
| `scripts/smoke_test.sh` | Скрипт проверки через Nginx |
| `jenkins/Dockerfile`, `jenkins/compose.yaml` | Jenkins с Docker CLI и Compose, порт `8081` |
| `Jenkinsfile` | Pipeline: режимы `deploy` и `rollback` |
| `docs/logs/` | Логи демонстрационных сборок |

Схема:

```
ПК -> localhost:8080 -> [nginx:80] -> [app:8000]      (сеть hello-stand_default, порт app на хост не публикуется)
ПК -> localhost:8081 -> [jenkins:8080] -> /var/run/docker.sock (Docker хоста)
```

## Требования

- Docker Desktop (Linux-контейнеры, WSL 2) или Docker Engine в Linux.
- Git. В Windows все команды выполняются в **Git Bash**.
- Свободные порты 8080 и 8081.

Для Windows и Git Bash (один раз):

```bash
git config --global core.autocrlf input
git config --global core.eol lf
echo 'export MSYS_NO_PATHCONV=1' >> ~/.bashrc && source ~/.bashrc   # чтобы Git Bash не портил пути /var/...
```

Все текстовые файлы хранятся с LF (`.gitattributes`), у `scripts/smoke_test.sh` в Git стоит режим `100755`.

## Запуск с нуля

```bash
git clone https://github.com/maximborissov-tech/hello-jenkins.git
cd hello-jenkins

# 1. Собрать и запустить Jenkins
docker compose -f jenkins/compose.yaml up -d --build

# 2. Пароль первого входа
docker exec jenkins cat /var/jenkins_home/secrets/initialAdminPassword
```

3. Открыть http://localhost:8081 и вставить пароль.
4. **Select plugins to install** -> **None** -> **Install**. Нужные плагины уже есть в образе.
5. Создать администратора, Jenkins URL оставить `http://localhost:8081/`.
6. Создать job (см. ниже) и запустить **Build Now**. Первый запуск выполняет `deploy`.
7. Открыть http://localhost:8080.

Тестовое окружение вручную поднимать не нужно, его создаёт первый `deploy`.

## Jenkins

### Образ и хранение данных

- Образ `jenkins-docker:lts` на базе `jenkins/jenkins:lts-jdk21`, в нём установлены `docker-ce-cli` и `docker-compose-plugin`.
- Настройки и история сборок хранятся в volume `jenkins_jenkins_home` (`/var/jenkins_home`) и переживают пересоздание контейнера.
- Порт Jenkins на ПК: `8081`.

### Плагины

Ставятся при сборке образа (`jenkins-plugin-cli`):

| Плагин | Зачем |
|---|---|
| `workflow-aggregator` (Pipeline) | Declarative Pipeline из Jenkinsfile |
| `git` | Получение исходников и Jenkinsfile из Git |
| `pipeline-stage-view` | Наглядные этапы на странице job |
| `timestamper` | Время в логах (`timestamps()`) |

### Настройки job

**New Item** -> имя `hello-jenkins` -> **Pipeline**:

| Поле | Значение |
|---|---|
| Definition | Pipeline script from SCM |
| SCM | Git |
| Repository URL | `https://github.com/maximborissov-tech/hello-jenkins.git` |
| Credentials | none |
| Branch Specifier | `*/main` |
| Script Path | `Jenkinsfile` |

Запуск ручной. Параметры `MODE` и `ROLLBACK_TAG` объявлены в Jenkinsfile и появляются после первого запуска (**Build with Parameters**).

### Доступ к Git

Репозиторий публичный, Jenkins клонирует его по HTTPS без учётных данных.
Для приватного репозитория: **Manage Jenkins -> Credentials** -> *Username with password* (логин GitHub + Personal Access Token с правом чтения репозитория), затем выбрать эти credentials в настройках job.

### Доступ к Docker

- В контейнер Jenkins монтируется `/var/run/docker.sock`. Docker CLI внутри Jenkins управляет Docker хоста, образы хранятся локально в нём же.
- Jenkins запускается от `root`, чтобы иметь доступ к сокету в Docker Desktop. Это допустимо только для локального учебного стенда.
- Пути bind mount в Compose считались бы на хосте, поэтому конфиг Nginx не монтируется, а копируется в образ.
- Из Jenkins сервис проверяется через опубликованный порт Nginx: `http://host.docker.internal:8080` (в `jenkins/compose.yaml` добавлено `host.docker.internal:host-gateway`).

## Pipeline

Опции: `disableConcurrentBuilds()` — запуски идут строго по очереди, новый ждёт в очереди и не прерывает предыдущий.

### Режим deploy

1. **Info**: SHA коммита из checkout (`git rev-parse HEAD`), тег `build-<BUILD_NUMBER>-<первые 12 символов SHA>`. Коммит и тег выводятся в лог.
2. **Nginx config test**: сборка `hello-nginx:<тег>` и `nginx -t` во временном контейнере. Работает и при первом запуске: благодаря `resolver 127.0.0.11` и переменной в `proxy_pass` Nginx не требует запущенного `app`.
3. **Build app image**: сборка `hello-app:<тег>` с меткой `org.opencontainers.image.revision=<SHA>`.
4. **Deploy** (только если 2 и 3 успешны): `hello-nginx:<тег>` -> `hello-nginx:current`, затем `docker compose up -d --pull never --force-recreate` с `APP_IMAGE=hello-app:<тег>` и `APP_VERSION=<тег>`. Используется уже собранный образ, повторной сборки нет.
5. **Smoke test**: `scripts/smoke_test.sh http://host.docker.internal:8080 <тег>`.

Если падает этап 2 или 3, этапы Deploy и Smoke test пропускаются и рабочее окружение не меняется.

### Режим rollback

1. **Rollback: validate tag**: пустой тег, недопустимые символы или отсутствие образа `hello-app:<тег>` останавливают pipeline **до изменения сервиса**. В лог выводится коммит, из которого собран образ.
2. **Rollback**: пересоздаётся только `app` (`--no-deps --force-recreate app`, `--pull never`) с `APP_VERSION=<тег>`. Nginx и Compose не меняются.
3. **Smoke test** с ожидаемой версией `<тег>`.

### Как выпустить новую версию

```bash
git commit -am "..." && git push
```

Jenkins -> `hello-jenkins` -> **Build with Parameters** -> `MODE=deploy` -> **Build**.

### Как откатить

```bash
docker images hello-app          # список локальных тегов
```

Jenkins -> **Build with Parameters** -> `MODE=rollback`, `ROLLBACK_TAG=build-1-15652895f04a` -> **Build**.

## Скрипт проверки

```bash
./scripts/smoke_test.sh <адрес> <ожидаемая_версия>
```

Проверяет за один проход:
- `GET /`: HTTP 200, текст после `Version: ` точно равен ожидаемой версии;
- `GET /health`: HTTP 200, тело `ok`;
- `GET /not-found-test`: HTTP 404.

Завершающий перевод строки допускается. На время старта контейнеров набор повторяется (`SMOKE_ATTEMPTS`, по умолчанию 15; `SMOKE_DELAY`, по умолчанию 2 с), но успех засчитывается только если **все** проверки прошли в одном проходе. При неуспехе выводятся причины, код выхода `1` (`2` — неверные аргументы).

## Ручная проверка

```bash
# текущая версия
curl -s http://localhost:8080/
docker inspect hello-stand-app-1 --format '{{range .Config.Env}}{{println .}}{{end}}' | grep APP_VERSION

# полный набор проверок (подставить текущий тег)
./scripts/smoke_test.sh http://localhost:8080 build-9-f940ac6b6d37; echo "exit=$?"

# проверка из контейнера Jenkins
docker exec -w /var/jenkins_home/workspace/hello-jenkins jenkins \
  bash scripts/smoke_test.sh http://host.docker.internal:8080 build-9-f940ac6b6d37

# порт приложения не опубликован (у app только 8000/tcp)
docker ps --format 'table {{.Names}}\t{{.Ports}}'

# конфиг Nginx вручную
docker build -t hello-nginx:check nginx && docker run --rm hello-nginx:check nginx -t
```

## Остановка

```bash
# тестовое окружение (переменные-заглушки нужны, т.к. в compose они обязательные)
APP_IMAGE=x APP_VERSION=x docker compose -f deploy/compose.yaml down

# Jenkins (настройки и история сохраняются в volume)
docker compose -f jenkins/compose.yaml down

# полная очистка, включая историю Jenkins
docker compose -f jenkins/compose.yaml down -v
docker rmi $(docker images 'hello-app' -q) $(docker images 'hello-nginx' -q)
```

## Демонстрация

| Сборка | Коммит | Режим | Тег / параметр | Результат |
|---|---|---|---|---|
| #1 | `1565289` | deploy | `build-1-15652895f04a` | SUCCESS, `Hello, world!` |
| #2 | `c6953f7` | deploy | `build-2-c6953f7f8d74` | SUCCESS, `Hello, DevOps!` |
| #3 | `c6953f7` | deploy | `build-3-c6953f7f8d74` | SUCCESS (случайный повторный deploy того же коммита) |
| #4 | — | rollback | `build-1-15652895f04a` | SUCCESS, вернулись `Hello, world!` и версия `build-1-...` |
| #5 | — | rollback | пустой тег | FAILURE до изменения сервиса |
| #6 | — | rollback | `build-999-000000000000` | FAILURE: образа нет, сервис не изменён |
| #7 | `854a3f7` | deploy | синтаксическая ошибка в Nginx | FAILURE на `nginx -t`, Build/Deploy пропущены, сервис `build-1` остался доступен |
| #8 | `93f61ab` | deploy | `build-8-93f61abe1bca` | SUCCESS после исправления |
| #9 | `f940ac6` | deploy | `build-9-f940ac6b6d37` | SUCCESS (исправленный smoke-тест для Git Bash) |

Логи всех сборок лежат в `docs/logs/`.
