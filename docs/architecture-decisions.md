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
są znormalizowane (`0–1`), od lewego górnego rogu zdjęcia.

Treningi ogólnodostępne są widoczne dla wszystkich zalogowanych użytkowników; admin zarządza
ich definicjami i wersjami. Prywatnymi treningami zarządza wyłącznie ich właściciel. Rola admina
nie daje dostępu do prywatnych treningów innych użytkowników. Każde wykonanie i jego nagranie
należą do wykonującego użytkownika, także dla treningu ogólnodostępnego. Zarządzanie wspólnym
treningiem nie daje adminowi dostępu do cudzych wykonań i nagrań.

Definicje obu rodzajów treningów są przechowywane w PostgreSQL, bez zapisu do R2. Trening
wskazuje wspólną wersję tablicy i korzysta z jej zdjęcia, bez tworzenia kopii pliku dla użytkownika.

Plan (`workouts`) ma jedną aktywną wersję, a prywatny plan dodatkowo właściciela. `workout_versions`
przechowuje niezmienną definicję: nazwę, wskazanie wersji tablicy i uporządkowane serie. Każda
seria ma `repetitions`, `hang_duration_seconds`, `rest_between_repetitions_seconds`,
`rest_after_set_seconds` oraz własne chwyty (`grips`): po jednym na dłoń `LEFT`/`RIGHT`, z
`hold_id` i listą palców. Różne serie mogą używać różnych chwytów i palców. Palce zapisujemy w
stałej kolejności od kciuka do małego palca, więc ta sama kombinacja ma jedną postać.

Serie wersji są jednym dokumentem JSONB w `workout_versions.sets`. Wersja jest zapisywana raz,
zawsze czytana w całości i nigdy nie jest zmieniana częściowo. Model domenowy waliduje dokument
przy zapisie i odczycie, a serwis sprawdza, że każdy `hold_id` należy do wskazanej wersji tablicy.
Wersje tablicy i ich chwyty są niezmienne i nieusuwalne, więc raz sprawdzone odwołanie nie może
się zdezaktualizować. Baza pilnuje klucza obcego do wersji tablicy, kształtu dokumentu (tablica
1–100 serii) i aktywnej wersji. Szczegółowych reguł serii i chwytów pilnuje model domenowy, a nie
baza. To świadomy wyjątek od zasady „reguły także w bazie”. Statystyki po chwytach wymagają
wtedy zapytań po JSONB.

Edycja tworzy nową wersję. Wykonanie wskazuje konkretną `workout_version`, więc późniejsze zmiany
nie zmieniają historii wykonań ani przypisanych nagrań. Przywrócenie starszej wersji zmienia
wskazanie aktywnej wersji, bez modyfikowania lub usuwania wersji. Aktywna wersja jest wybierana
do kolejnych wykonań; po przywróceniu nie musi mieć najwyższego numeru. Następna edycja nadaje
numer większy niż wszystkie dotychczasowe wersje tego treningu.

Chwyt ma nazwę, typ oraz prostokąt `position: {x, y, width, height}` względem całego kadru.
Prostokąt musi mieścić się w zdjęciu. Admin zaznacza obszary na zdjęciu i ręcznie wpisuje
opcjonalne `depth_mm`; głębokości nie wyznaczamy z pikseli. Zmiana zdjęcia lub definicji chwytów
wymaga nowej wersji tablicy. Początkowe obszary dla przesłanych zdjęć Beastmaker 1000 i 2000
są danymi szkicowymi w `backend/data/hangboards/catalog.draft.json`, do sprawdzenia w panelu
przed publikacją. Brak typu lub głębokości w szkicu nie oznacza zera.

Zdjęcia JPEG/PNG i nagrania MP4 przesłane do backendu są zapisywane przez FastAPI w prywatnym R2. W bazie zapisujemy
metadane, nie pliki i nie adresy odczytu. Po sprawdzeniu dostępu API wydaje krótko ważny adres
odczytu, bez własnej domeny mediów. Pierwsza wersja nie obejmuje timera, sesji na żywo,
udostępniania treningów ani transkodowania wideo.

Zapis mediów używa jednego `commit` dla metadanych i powiązania; `flush` wykonuje się
automatycznie podczas zatwierdzania. Jawne odrzucenie danych lub ograniczeń przez bazę
powoduje rollback i usunięcie pliku z R2. Przy nieznanym wyniku `commit` zachowujemy plik
i logujemy jego identyfikator.

API zapisuje pełne definicje, a nie częściowe patche. Odpowiedź treningu zachowuje płaskie pola
`name`, `hangboard_id`, `hangboard_version` i `sets`, z identyfikatorem i metadanymi wersji.
W serii jedna dłoń ma co najwyżej jeden chwyt; obie dłonie mogą użyć tego samego chwytu. Typ
chwytu jest wymagany przy publikacji; `depth_mm` pozostaje opcjonalne. Błędy 422 dla poprawnego
formatu niezgodnego z danymi mają stały opis przyczyny (brak wersji tablicy, obcy chwyt, czas
wykonania z przyszłości), bez powtarzania treści żądania.

Publikacja tablicy zapisuje zdjęcie i definicję jednym żądaniem multipart (`image`, `definition`).
Nie wystawiamy niezwiązanych plików ani dowolnego odczytu po identyfikatorze mediów. Nagranie
jest opcjonalnym, oddzielnym uploadem do własnego wykonania; istniejącego nagrania nie nadpisujemy.
Historia przyjmuje dokładną wykonaną wersję i czas ze strefą czasową, nie późniejszy niż czas
serwera plus 5 minut. Tolerancja pokrywa zegary telefonów, które spieszą się względem serwera.
Żądania uploadu mają również limit podczas odbierania treści, niezależnie od `Content-Length`.

W bazie aktywną definicję wskazuje `workouts.active_version` z odroczonym kluczem obcym
`(id, active_version)` do własnej wersji. Zapis wersji treningu blokuje jego tożsamość w
transakcji; publikacje tablicy używają transakcyjnej blokady doradczej po slugu, również przy
pierwszej publikacji. Zapobiega to kolizjom numerów bez jawnego `flush`. Listy treningów są
sortowane od najnowszego (`workouts.created_at`).

Upload nie trzyma połączenia z bazą ani blokady podczas wysyłki do R2. Serwis kończy
transakcję odczytu przed wysyłką, a blokadę i zapis wykonuje dopiero po niej, w krótkiej
transakcji. Nagranie dołączamy warunkowo (`recording_id IS NULL`). Gdy równoległy upload wygra,
przegrany dostaje 409, a jego obiekt jest usuwany z R2.

Admin i użytkownik korzystają z tych samych operacji na treningach z jawnym zakresem:
identyfikator właściciela albo zakres wspólny. Brak wartości (`None`) nie oznacza zakresu admina.

Ten zakres udostępnia tworzenie, odczyt, dopisywanie wersji i przywracanie. Nie obejmuje endpointów
usuwania ani archiwizacji. Panel Streamlit pozostaje kolejnym sprintem; korzysta wyłącznie z API.

### Uruchamianie lokalne i Railway

Dla POC używamy przepływu `feature -> PR do main`, bez osobnej gałęzi `dev`. CI uruchamia się
dla PR-ów do `main` i pushów na `main`. Po zielonym CI dla pusha wdrażamy do jednego środowiska
`development` na Railway. GitHub używa środowiska o tej samej nazwie, z tokenem projektu
ograniczonym do tego środowiska i adresem API do testu `/health`. PR nie uruchamia wdrożenia.
SonarQube Cloud analizuje `main` i PR-y do `main`, zgodnie z ograniczeniami planu Free.
CI czeka na przetworzenie raportu i wynik Quality Gate. Błąd, odrzucony gate lub przekroczenie
limitu oczekiwania kończy CI niepowodzeniem i blokuje wdrożenie.

Lokalny `make boot` buduje obraz backendu i uruchamia API oraz PostgreSQL w Docker Compose.
API czeka na gotowość bazy, wykonuje migracje i dopiero potem rozpoczyna obsługę żądań.
Wolumen bazy pozostaje po `make down`. Alternatywny `make dev` uruchamia backend na hoście
z automatycznym przeładowaniem, a bazę pozostawia w Compose.

Railway uruchamia sam obraz backendu; PostgreSQL jest osobną usługą, wskazaną przez `DATABASE_URL`.
Migracje na Railway wykonuje polecenie pre-deploy, przed przełączeniem ruchu. Lokalnego Compose
nie używamy jako konfiguracji wdrożenia na Railway.
