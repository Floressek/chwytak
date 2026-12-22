# Logi w Grafanie

```
API (stdout, JSON) ──> Railway ──> Locomotive ──> Grafana Cloud Logs (Loki) ──> dashboard
                        └ logi HTTP z brzegu ┘
```

API wypisuje jeden obiekt JSON na linię. Railway zbiera te linie, a [Locomotive](https://github.com/brody192/locomotive)
(osobna usługa w tym samym środowisku Railway) subskrybuje je przez API Railway i wysyła do Loki.
Aplikacja nie zna Grafany: awaria drenu nie wpływa na obsługę żądań.

## Koszt

- [Grafana Cloud Free](https://grafana.com/pricing/): 50 GB logów miesięcznie, 14 dni retencji, 3 aktywnych
  użytkowników, bez karty.
- Locomotive działa na Railway i zużywa jego limit jak każda inna usługa.

## Uruchomienie

### 1. Grafana Cloud

1. Załóż konto i stos w regionie UE (logi zawierają adresy IP, patrz [Prywatność](#prywatność)).
2. Cloud Portal → stos → karta **Loki** → **Details**: skopiuj **URL** i **User** (liczba).
3. **Administration → Cloud access policies → Create access policy**: tylko zakres `logs:write`.
   Następnie **Add token**. Token widać tylko raz.

### 2. API na Railway

Ustaw w usłudze `api` zmienną `LOG_FORMAT=json` i wdróż ją z kodem z tej gałęzi. Bez niej logi pozostaną
tekstem: poziomy i wyjątki w Grafanie będą błędne.

### 3. Locomotive na Railway

1. Dodaj usługę z szablonu [Locomotive](https://railway.com/deploy/locomotive) w tym samym projekcie i środowisku co `api`.
2. W **Settings → Source** zmień obraz z `:latest` na `ghcr.io/brody192/locomotive:0.6.6`. To kod innej
   firmy z tokenem do Railway, więc nie powinien aktualizować się sam.
3. Ustaw zmienne (sekrety oznacz jako *sealed*):

| Zmienna | Wartość |
| --- | --- |
| `LOCOMOTIVE_RAILWAY_API_KEY` | Token z [railway.com/account/tokens](https://railway.com/account/tokens). Token projektu (`RAILWAY_TOKEN` z GitHuba) nie działa. |
| `LOCOMOTIVE_ENVIRONMENT_ID` | Uzupełnia się samo |
| `LOCOMOTIVE_SERVICE_IDS` | ID usługi `api` (kolejne po przecinku) |
| `LOCOMOTIVE_WEBHOOK_MODE` | `loki` |
| `LOCOMOTIVE_WEBHOOK_URL` | `https://<User>:<token>@<host z URL>/loki/api/v1/push` |
| `LOCOMOTIVE_ENABLE_HTTP_LOGS` | `true`; bez tego panele HTTP są puste |

Token Railway daje dostęp do wszystkiego, do czego ma go jego właściciel. README Locomotive 0.6.6
dopuszcza token workspace, a strona szablonu mówi, że takie tokeny nie działają. Warto zacząć od
workspace, bo ma węższy zakres, a tokenu konta użyć dopiero po błędzie autoryzacji.

### 4. Dashboard

**Dashboards → New → Import**, wgraj [`grafana-dashboard.json`](grafana-dashboard.json) i wybierz źródło Loki
swojego stosu. Dashboard zakłada, że usługa na Railway nazywa się `api`.

### 5. Sprawdzenie

W **Explore** uruchom `{service_name="api", log_type="environment"}` i rozwiń wpis. Powinien mieć
`level`, `logger` oraz `detected_level`. Jeśli brakuje `level`, sprawdź `LOG_FORMAT`. Jeśli nie ma
żadnych wpisów, zajrzyj do logów usługi Locomotive.

Zrób to, zanim zaufasz dashboardowi: bez `level` kafelek „Błędy aplikacji” pokaże 0, a nie awarię.

## Przydatne zapytania

```logql
# Błędy razem z tracebackiem
{service_name="api", log_type="environment"} | detected_level="error"

# Historia jednego treningu; logfmt wyciąga pola klucz=wartość z komunikatu
{service_name="api"} |= "Workout" | logfmt | workout_id="<uuid>"

# Najwolniejsze żądania
{service_name="api", log_type="http"} | totalDuration > 1000
```

## Prywatność

- Dashboard pokazuje tylko liczby i czasy, więc można go udostępnić przez **Share → Share externally**.
  Nie dodawaj do niego panelu z treścią logów: są w niej adresy IP i identyfikatory użytkowników.
  Dokumentacja Grafany nie mówi wprost, czy plan Free obejmuje udostępnianie na zewnątrz.
- Do Grafany trafiają adresy IP (log dostępu uvicorna i logi HTTP) oraz `User-Agent` (logi HTTP).
- Nie ustawiaj `LOG_LEVEL=DEBUG` na Railway. Biblioteka S3 wypisuje wtedy podpisy adresów do prywatnych plików.
- Tokeny i treść żądań nie są logowane, a błędy bazy nie zawierają parametrów zapytań (`hide_parameters`).
  Wyjątek: nieobsłużone naruszenie ograniczenia wypisałoby wartość wiersza w polu `DETAIL` z PostgreSQL.
  Zapisy treningów, tablic i mediów zamieniają takie błędy na 409, zanim trafią do logów.

## Ograniczenia

- Alembic loguje na stderr, więc Railway oznacza jego wpisy INFO jako błędy. Dashboard je pomija.
- Panel administratora i PostgreSQL logują tekstem na stderr. Po dodaniu ich ID wszystkie takie wpisy
  będą miały poziom `error`.
- Railway odrzuca logi powyżej 500 linii na sekundę na replikę.
