# Laravel Docker Base

Publiczny, wielowersyjny runtime dla małych aplikacji Laravel. Ten sam obraz bazowy działa w development i production, a role procesu są wybierane zmiennymi środowiskowymi.

## Obrazy

Obrazy są publikowane jako `ghcr.io/gracjankubicki/laravel-php`:

| PHP | Moving tag | Platformy |
|---|---|---|
| 8.3 | `8.3` | `linux/amd64`, `linux/arm64` |
| 8.4 | `8.4` | `linux/amd64`, `linux/arm64` |
| 8.5 | `8.5` | `linux/amd64`, `linux/arm64` |

Każdy build publikuje też niezmienny tag `8.x-sha-<commit>`. Release `v0.1.0` publikuje dodatkowo `8.x-v0.1.0`. W produkcji przypinaj pełny digest:

```dockerfile
ARG BASE_IMAGE=ghcr.io/gracjankubicki/laravel-php:8.5@sha256:<digest>
FROM ${BASE_IMAGE}

COPY --chown=app:app . /var/www/html
```

## Runtime

Obraz zawiera:

- PHP-FPM oraz PHP CLI;
- Nginx na porcie `8080`;
- Supervisor jako PID 1;
- Composer;
- rozszerzenia `bcmath`, `exif`, `gd`, `intl`, `opcache`, `pcntl`, `pdo_mysql`, `pdo_pgsql`, `redis`, `sockets` i `zip`;
- użytkownika aplikacji `app` i katalog roboczy `/var/www/html`.

Node, baza danych, Redis server, mail oraz storage nie są częścią obrazu. Assety buduj w osobnym etapie Node, a usługi podłączaj przez env.

## Role procesowe

Domyślnie kontener uruchamia web, jeden queue worker i scheduler. Każdą rolę można wyłączyć, dzięki czemu ten sam image działa także jako osobny web lub worker.

Supervisor ponownie uruchamia procesy także po poprawnym wyjściu z kodem `0`, dlatego `queue:restart` i `QUEUE_MAX_TIME` bezpiecznie recyklują workery. Przy więcej niż jednej replice uruchamiaj scheduler tylko w jednym tasku albo zabezpiecz zadania Laravel przez `onOneServer`; na pozostałych replikach ustaw `RUN_SCHEDULER=false`.

| Zmienna | Domyślnie | Znaczenie |
|---|---:|---|
| `RUN_WEB` | `true` | Uruchamia Nginx i PHP-FPM |
| `RUN_QUEUE` | `true` | Uruchamia `php artisan queue:work` |
| `RUN_SCHEDULER` | `true` | Uruchamia `php artisan schedule:work` |
| `QUEUE_CONNECTION` | `database` | Połączenie przekazane do `queue:work` |
| `QUEUE_NAMES` | `default` | Lista kolejek rozdzielona przecinkami |
| `QUEUE_WORKERS` | `1` | Liczba procesów workera, od 1 do 32 |
| `QUEUE_SLEEP` | `3` | Czas oczekiwania workera |
| `QUEUE_TRIES` | `3` | Liczba prób joba |
| `QUEUE_TIMEOUT` | `90` | Limit joba; musi być niższy od shutdown timeout |
| `QUEUE_MAX_TIME` | `3600` | Czas życia workera; `0` wyłącza limit |
| `SHUTDOWN_TIMEOUT` | `100` | Wewnętrzny limit zamknięcia, maksymalnie 110 s |
| `HEALTHCHECK_PATH` | `/up` | Endpoint aplikacji sprawdzany dla roli web |
| `OPCACHE_VALIDATE_TIMESTAMPS` | `false` | Ustaw `true` przy bind mouncie w development |

Przykłady:

```bash
# All-in-one
docker run --rm -p 8080:8080 app-image

# Tylko web
docker run --rm -e RUN_QUEUE=false -e RUN_SCHEDULER=false app-image

# Cztery workery bez weba i schedulera
docker run --rm \
  -e RUN_WEB=false \
  -e RUN_SCHEDULER=false \
  -e QUEUE_WORKERS=4 \
  app-image
```

Nie można wyłączyć wszystkich ról. Niepoprawna konfiguracja kończy kontener kodem `64` przed startem Supervisora.

## Graceful shutdown

`supervisord` działa w foreground jako PID 1. Po `SIGTERM` przekazuje właściwe sygnały całym grupom procesów:

- Nginx i PHP-FPM dostają `SIGQUIT`;
- queue worker i scheduler dostają `SIGTERM`;
- Supervisor czeka maksymalnie `SHUTDOWN_TIMEOUT`, a potem kończy pozostałą grupę.

Dla ECS/Fargate ustaw `stopTimeout: 120`. Domyślny job ma timeout 90 sekund, a runtime zachowuje 20 sekund marginesu przed `SIGKILL` AWS. Dłuższy job musi być idempotentny i bezpiecznie ponawialny.

W aplikacji ustaw `retry_after` lub SQS Visibility Timeout powyżej `QUEUE_TIMEOUT`, aby drugi worker nie pobrał joba przed zakończeniem pierwszej próby.

Load balancer powinien wyrejestrować task przed wysłaniem sygnału stop. Endpoint wskazany przez `HEALTHCHECK_PATH` musi odpowiadać kodem 2xx.

## Development i production

Dev i prod powinny wskazywać ten sam tag lub digest obrazu bazowego. Różni się wyłącznie sposób dostarczenia kodu:

- dev montuje repozytorium jako bind mount i może uruchamiać osobny kontener Vite;
- prod kopiuje kod, `vendor` i zbudowane assety do jednego immutable obrazu aplikacji.

Nie twórz osobnego wariantu base `dev`. Narzędzia aplikacyjne dodawaj w jej wieloetapowym Dockerfile albo osobnych usługach.

## Budowanie i testy

Wymagane są Docker oraz ShellCheck.

```bash
make lint
make build PHP_VERSION=8.5
make test PHP_VERSION=8.5
make test-all
```

Smoke test buduje fixture, sprawdza rozszerzenia i konfiguracje, uruchamia all-in-one oraz każdą rolę osobno, a następnie wysyła `SIGTERM` i mierzy czas zamknięcia.

## Publikacja

Push do `main` uruchamia testy PHP 8.3–8.5, a po ich przejściu buduje `amd64` i `arm64`, generuje SBOM/provenance, publikuje obrazy do GHCR i blokuje workflow przy naprawialnej luce krytycznej wykrytej przez Trivy. Workflow używa repozytoryjnego `GITHUB_TOKEN`; obraz nie wymaga sekretów registry.

## Dodawanie wersji PHP

Nową wspieraną wersję dodaj do macierzy workflow i `make test-all`, a następnie potwierdź ten sam zestaw rozszerzeń oraz smoke obu platform. Nie kopiuj Dockerfile per wersja — `PHP_VERSION` pozostaje jedyną różnicą runtime.

## Bezpieczeństwo

Obraz nie zawiera kodu aplikacji, kluczy SSH ani danych firmowych. Nigdy nie kopiuj do niego `.env`, tokenów Composer/NPM ani kluczy deploymentowych. Sekrety przekazuj wyłącznie w runtime lub jako BuildKit secrets w Dockerfile aplikacji.
