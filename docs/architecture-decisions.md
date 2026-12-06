# Decyzje architektoniczne

### Backend i interfejsy

Jeden backend FastAPI obsługuje mobilne REST API i udostępnia chronione operacje panelu.
Panel Streamlit to osobna usługa webowa i obraz na Railway w tym samym repozytorium. Nie łączy się
bezpośrednio z PostgreSQL ani R2. API zachowuje prefiks `/api/v1`, a sonda Railway używa `/health`.
Routery walidują transport; serwisy podejmują decyzje i sterują transakcjami; domena nie ma I/O.

### Tożsamość i uprawnienia

Google ID tokeny są sprawdzane pod kątem podpisu, wystawcy, ważności i dokładnego `aud`. Mobilne
logowanie i Streamlit mają odrębne identyfikatory, a konto jest powiązane ze stabilnym `sub`, nie
z adresem e-mail. Token Google z telefonu jest wymieniany na krótko ważny token API oraz losowy
token odświeżania. Baza zapisuje skrót SHA-256 i bezwzględny termin ważności sesji. Rotacja zużywa
dotychczasowy skrót atomowo; wylogowanie unieważnia bieżący token odświeżania.

Każde żądanie do `/api/v1/admin` wymaga aktualnego tokenu Google dla panelu i roli `admin`
w bazie. Token mobilnego API nie jest tam akceptowany. Operator nadaje i odbiera rolę poza REST API
na podstawie zweryfikowanego `sub`. Przykład dla zarejestrowanego wcześniej konta:

```sql
UPDATE users SET role = 'admin' WHERE google_subject = '<verified Google sub>';
```

### Katalog, treningi i pliki

Katalog jest wspólny i wymaga logowania. Publikacja zdjęcia lub pozycji chwytów tworzy nową,
niezmienną wersję tablicy; zapisany plan treningowy wskazuje konkretną wersję. Współrzędne chwytu
są znormalizowane (`0–1`), od lewego górnego rogu zdjęcia. Plany są prywatne, a nagranie należy do
wykonania planu. Dostęp do wykonania lub nagrania wymaga własności planu.

Zdjęcia JPEG/PNG i nagrania MP4 są wysyłane przez FastAPI do prywatnego R2. W bazie zapisujemy
metadane, nie pliki i nie adresy odczytu. Po sprawdzeniu dostępu API wydaje krótko ważny adres
odczytu, bez własnej domeny mediów. Pierwsza wersja nie obejmuje timera, sesji na żywo,
udostępniania treningów ani transkodowania wideo.

Zapis mediów używa jednego `commit` dla metadanych i powiązania; `flush` wykonuje się
automatycznie podczas zatwierdzania. Jawne odrzucenie danych lub ograniczeń przez bazę
powoduje rollback i usunięcie pliku z R2. Przy nieznanym wyniku `commit` zachowujemy plik
i logujemy jego identyfikator.

### Uruchamianie lokalne i Railway

Dla POC używamy przepływu `feature -> PR do main`, bez osobnej gałęzi `dev`. CI uruchamia się
dla PR-ów do `main` i pushów na `main`. Po zielonym CI dla pusha wdrażamy do jednego środowiska
`development` na Railway. GitHub używa środowiska o tej samej nazwie, z tokenem projektu
ograniczonym do tego środowiska i adresem API do testu `/health`. PR nie uruchamia wdrożenia.
SonarQube Cloud analizuje `main` i PR-y do `main`, zgodnie z ograniczeniami planu Free.

Lokalny `make boot` buduje obraz backendu i uruchamia API oraz PostgreSQL w Docker Compose.
API czeka na gotowość bazy, wykonuje migracje i dopiero potem rozpoczyna obsługę żądań.
Wolumen bazy pozostaje po `make down`. Alternatywny `make dev` uruchamia backend na hoście
z automatycznym przeładowaniem, a bazę pozostawia w Compose.

Railway uruchamia sam obraz backendu; PostgreSQL jest osobną usługą, wskazaną przez `DATABASE_URL`.
Migracje na Railway wykonuje polecenie pre-deploy, przed przełączeniem ruchu. Lokalnego Compose
nie używamy jako konfiguracji wdrożenia na Railway.
