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

Każde żądanie do `/api/v1/admin` wymaga aktualnego tokenu Google dla panelu i adresu z listy
`ADMIN_EMAIL`, wczytanej przy starcie backendu. Zmienna zawiera jeden lub dwa różne adresy,
oddzielone przecinkiem; brak lub pusta wartość zamyka dostęp do panelu. Błędne adresy, duplikaty
lub więcej niż dwa wpisy zatrzymują start. Porównanie pomija wielkość liter i białe znaki w konfiguracji,
bez rozwijania aliasów Gmail. Zmiana listy wymaga restartu backendu; od tego momentu każde żądanie,
także w istniejącej sesji panelu, stosuje nową listę.

Adres pochodzi wyłącznie z podpisanego tokenu Google z `email_verified=true`. Dopuszczamy Gmail
oraz konta Workspace z `hd`, dla których Google potwierdza bieżącą własność adresu; sama weryfikacja
zewnętrznego e-maila przy zakładaniu konta Google nie wystarcza. Konto nadal jest wiązane ze stabilnym
`sub`. Pierwszy dopuszczony login panelu rejestruje brakującą tożsamość bez wcześniejszego logowania
mobilnego. Odpowiedź panelu ma rolę `admin`, ale nie nadajemy trwałej roli w bazie. Istniejące `users.role`
pozostaje dla zgodności schematu i nie przyznaje dostępu do panelu. Token mobilnego API nie jest
akceptowany przez ścieżki admina.

Ta decyzja zastępuje ręczne nadawanie roli SQL-em: jedynym źródłem uprawnień panelu jest `ADMIN_EMAIL`.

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
przechowuje niezmienną definicję: nazwę, opis, poziom, czas rozgrzewki, wskazanie wersji tablicy
i uporządkowane serie. Każda seria ma `repetitions`, `hang_duration_seconds`,
`rest_between_repetitions_seconds`, `rest_after_set_seconds` oraz własne chwyty (`grips`): po jednym
na dłoń `LEFT`/`RIGHT`, z `hold_id` i listą palców. Różne serie mogą używać różnych chwytów i palców.
Palce zapisujemy w stałej kolejności od kciuka do małego palca, więc ta sama kombinacja ma jedną
postać.

Opis (`description`, do 2000 znaków, pusty oznacza brak), poziom (`level`: `BEGINNER`,
`INTERMEDIATE`, `ADVANCED` albo `null`) i rozgrzewka (`warmup_seconds`, 0 oznacza brak rozgrzewki)
są kolumnami wersji z ograniczeniami w bazie. Seria może dodatkowo mieć ćwiczenie (`exercise`:
`name` i opcjonalny `description`), technikę (`technique`: `OPEN_HAND`, `HALF_CRIMP`, `FULL_CRIMP`,
`THREE_FINGER_DRAG`, `TWO_FINGER_POCKET`) i dodatkowe obciążenie (`added_load_kg`, większe od 0,
najwyżej 500). Te pola należą do dokumentu serii i podlegają tej samej walidacji domenowej co chwyty.
`null` oznacza wartość niewybraną, a nie poziom podstawowy czy zerowe obciążenie. Wszystkie nowe
pola są opcjonalne, więc wcześniejsze wersje i klienci, którzy ich nie wysyłają, pozostają poprawni.
Niewybranych pól serii nie zapisujemy w dokumencie: seria bez nich ma ten sam kształt co przed
zmianą, więc poprzednia wersja API odczyta ją podczas wdrożenia. Wersje, które używają tych pól,
odczyta dopiero nowy kod.

Kolejne serie z równym `exercise` aplikacja pokazuje jako jedno ćwiczenie, a seria bez niego jest
osobnym ćwiczeniem. Grupowanie zapisujemy w seriach, a nie w osobnej liście ćwiczeń, bo panel
edytuje serie jako płaską listę: dodanie lub usunięcie serii nie może unieważnić definicji.

Serie wersji są jednym dokumentem JSONB w `workout_versions.sets`. Wersja jest zapisywana raz,
zawsze czytana w całości i nigdy nie jest zmieniana częściowo. Model domenowy waliduje dokument
przy zapisie i odczycie, a serwis sprawdza, że każdy `hold_id` należy do wskazanej wersji tablicy.
Wersje tablicy i ich chwyty są niezmienne. Tablicę można usunąć tylko w całości i tylko wtedy,
gdy nie wskazuje na nią żaden trening, więc raz sprawdzone odwołanie nie może się zdezaktualizować. Baza pilnuje klucza obcego do wersji tablicy, kształtu dokumentu (tablica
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

Zdjęcia JPEG/PNG, nagrania wykonań i wideo instruktażowe MP4 przesłane do backendu są zapisywane przez FastAPI w prywatnym R2. W bazie zapisujemy
metadane, nie pliki i nie adresy odczytu. Po sprawdzeniu dostępu API wydaje krótko ważny adres
odczytu, bez własnej domeny mediów. Pierwsza wersja nie obejmuje timera, sesji na żywo,
udostępniania treningów ani transkodowania wideo.

Zapis mediów używa jednego `commit` dla metadanych i powiązania; `flush` wykonuje się
automatycznie podczas zatwierdzania. Jawne odrzucenie danych lub ograniczeń przez bazę
powoduje rollback i usunięcie pliku z R2. Przy nieznanym wyniku `commit` zachowujemy plik
i logujemy jego identyfikator.

API zapisuje pełne definicje, a nie częściowe patche. Odpowiedź treningu zachowuje płaskie pola
`name`, `description`, `level`, `warmup_seconds`, `hangboard_id`, `hangboard_version` i `sets`,
z identyfikatorem i metadanymi wersji.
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

Ten zakres udostępnia tworzenie, odczyt, dopisywanie wersji, przywracanie i usuwanie (opis niżej).
Archiwizacji nie ma. Panel Streamlit jest zaimplementowany w `admin/` i korzysta wyłącznie z API.

### Usuwanie definicji

Admin może trwale usunąć (hard delete) całą tablicę albo cały trening publiczny; nie usuwamy
pojedynczych wersji. Tablicę usuwamy ze wszystkimi wersjami, chwytami i zdjęciami tylko wtedy,
gdy nie używa jej żaden trening, także prywatny trening użytkownika. Trening publiczny usuwamy
ze wszystkimi wersjami i wideo tylko wtedy, gdy nikt go nie wykonał. W przeciwnym razie API zwraca
409 `Resource is still in use`; treningi, historia i nagrania użytkowników nigdy nie są kasowane
kaskadowo. Pilnują tego nieodroczone klucze obce bez `ON DELETE`, więc blokada działa także
przy wyścigu z nowym treningiem lub wykonaniem.

Użytkownik może w aplikacji usunąć własny prywatny trening (`DELETE /workouts/{id}`). Usunięcie
obejmuje wszystkie wersje oraz jego własne wykonania tego treningu i ich nagrania; aplikacja musi
o tym ostrzec. Wykonania prywatnego treningu może mieć tylko właściciel. Repozytorium mimo to
kasuje wyłącznie jego wykonania, a każde inne zablokowałby klucz obcy (409). Cudzego ani wspólnego
treningu tą ścieżką nie da się usunąć (404).

Najpierw zatwierdzamy usunięcie wierszy, a dopiero potem usuwamy obiekty z R2. Błąd usuwania
obiektu jest logowany i zostawia nieużywany plik, nigdy odwołanie do brakującego pliku.

### Wideo instruktażowe

Admin może dołączyć jedno opcjonalne wideo MP4 do wersji treningu publicznego. Wideo należy do
wersji: nowe wideo lub jego usunięcie tworzy nową wersję, a przywrócenie starszej wersji przywraca
też jej wideo. Zapis wersji w panelu to jedno żądanie multipart: `definition` (JSON), opcjonalne
`video` i opcjonalne `remove_video`. Bez nowego pliku nowa wersja zachowuje wideo aktywnej wersji.
Plik trafia najpierw do R2, a wersja do bazy w krótkiej transakcji, tak jak zdjęcie tablicy.
Limit rozmiaru jest wspólny z nagraniami wykonań (`RECORDING_UPLOAD_MAX_BYTES`).

`workout_versions.video_id` ma klucz obcy do `media_assets`. Wersje jednego treningu mogą dzielić
plik, inne treningi nigdy. Odpowiedź treningu ma pole `has_video`, a krótko ważny adres zwraca
`GET /workouts/{id}/video?version=N`. Endpointy mobilne dla prywatnych treningów nadal przyjmują
JSON i nie obsługują wideo.

### Panel administratora

Panel jest osobnym projektem uv i obrazem, bez zależności od implementacji backendu. Korzysta
z `/api/v1/admin`, nigdy bezpośrednio z PostgreSQL lub R2. Streamlit obsługuje OIDC (stan i nonce)
z osobnym klientem Google Web; panel przekazuje ID token wyłącznie w serwerowych wywołaniach API.
Sprawdzenie `/admin/me` następuje przy każdym przebiegu, a backend ponownie sprawdza listę e-maili na
każdym żądaniu. Wygasły token wymaga ponownego logowania. Nie ma obejścia autoryzacji do developmentu.

Konfiguracja pochodzi z `panel.config.Settings`. Launcher tworzy wymagany przez Streamlit plik
auth w prywatnym katalogu tymczasowym; sekrety nie trafiają do repozytorium ani argumentów procesu.
Panel otrzymuje wyłącznie własne zmienne, bez kluczy bazy, R2 i JWT dla aplikacji mobilnej.

Prostokąty rysujemy, przesuwamy i skalujemy na zdjęciu; pola liczbowe pozwalają poprawić pozycję.
Głębokość pozostaje ręcznym, opcjonalnym polem. Szkice Beastmakerów są wczytywane lokalnie i
wymagają przeglądu przed publikacją. Szkic należy do sesji; eksport JSON pozwala zachować go
po odświeżeniu lub restarcie. Zdjęcie i definicja są publikowane razem. Panel nie zmienia zdjęć.

Trening publiczny wskazuje dokładną wersję tablicy. Każda seria ma własne chwyty i dwa rodzaje
przerw. Panel edytuje opis, poziom i rozgrzewkę planu; ćwiczenie, technikę i obciążenie serii
przenosi do nowej wersji bez zmian. Nowe pola wdrażamy najpierw w API, potem w panelu: starsze API
odrzuca nieznane pola definicji. Edycja dopisuje wersję, a przywrócenie zmienia aktywną definicję. Prywatne dane użytkowników
nie są pokazywane w panelu. Panel usuwa tablice i treningi publiczne według reguł z sekcji
o usuwaniu, po potwierdzeniu nieodwracalności. Pozwala też wgrać, podejrzeć lub usunąć wideo
w nowej wersji treningu.

Testy UI korzystają ze Streamlit AppTest i podstawionego HTTP, bez sieci. Testy przeglądarkowe
używają osobnej bazy PostgreSQL i lokalnych adapterów OIDC/R2, dostępnych tylko z loopback;
adaptery znajdują się w kodzie testów i nie trafiają do obrazów uruchomieniowych.

### Aplikacja mobilna

Aplikacja Flutter jest podzielona według funkcji (`lib/features/<nazwa>/`), a każda funkcja ma
warstwy `domain`, `data`, `application` i `presentation`. Zależności wskazują do środka:
`presentation -> application -> domain`, a `data` implementuje repozytoria, których potrzebuje
`application`. `domain` nie importuje Fluttera, Riverpoda, Drift ani Dio i nie odczytuje zegara;
czas i identyfikatory dostaje jako parametry. `lib/core/` zawiera wspólną infrastrukturę
(konfigurację, klienta HTTP, bazę, silnik kolejki synchronizacji, motyw i wspólne widgety) i nie
importuje funkcji. Widgety nie korzystają bezpośrednio z bazy ani z klienta HTTP. Kierunek
importów sprawdza `mobile/test/architecture_test.dart`.

Interfejsy repozytoriów należą do `domain`, a ich implementacje na Drift i klasy dostępu do danych
(DAO) do `data` danej funkcji. Tabele mają wyłącznie proste kolumny i leżą w `core/database`,
więc baza nie zna modeli domenowych; repozytoria mapują wiersze na modele. `application`
deklaruje providery repozytoriów bez implementacji, a `app/composition.dart` (jedyne miejsce,
które zna jednocześnie bazę, klienta HTTP i funkcje) podpina implementacje i rejestruje handlery
synchronizacji. Testy podmieniają te same providery.

Stan aplikacji jest podzielony na providery Riverpod dla poszczególnych funkcji zamiast jednego
globalnego stanu. Providery deklarujemy ręcznie, bez `riverpod_generator`. Listy (tablice, plany,
historia, ostatnia sesja, liczniki kolejki, preferencje) są strumieniami zapytań Drift, więc baza
jest jedynym źródłem prawdy, a ekran odświeża się także po zapisie wykonanym przez synchronizację.
Kontrolery funkcji tylko zapisują. Przed pierwszą klatką aplikacja zasila bazę wbudowanymi danymi
i czeka na pierwsze wartości strumieni. Modele i ich serializację JSON generują `freezed`
i `json_serializable`.

Ekrany z dłuższym stanem mają kontroler w `application`: trening prowadzi `RunnerController`,
a edycję planu `WorkoutEditorController`. Oba są providerami `autoDispose.family` dla jednego
planu. Widget zostawia sobie tylko to, co dotyczy samego widoku: timer odświeżania, obserwację
cyklu życia aplikacji, okna dialogowe i stan pól tekstowych. Czas daje `clockProvider`, a dźwięk,
blokadę wygaszania ekranu i wibracje interfejs `TrainingEffects` z `domain`, więc oba kontrolery
da się testować bez widgetów. Szkic planu (`WorkoutDraft`) jest niemutowalnym modelem
w `domain`. Liczby trzyma jako wpisany tekst, żeby niedokończone wpisy przetrwały do zapisu,
a walidacja zwraca pierwszy problem (`DraftIssue`) zamiast komunikatu. Edytor zapisuje szkic
chwilę po każdej zmianie i przy zamknięciu, ale tylko gdy użytkownik coś zmienił: szkic
nieruszonego planu zasłoniłby jego nowsze wersje przy następnym otwarciu. Zapis planu usuwa
szkic, a szkicu w nieznanym formacie aplikacja nie przywraca.

Interfejs pokazuje błędy tylko przez `userMessage` z `core/errors`. Komunikat wynika z typu
błędu i statusu HTTP i nigdy nie zawiera treści wyjątku ani odpowiedzi serwera, która może być
po angielsku, techniczna albo zawierać prywatne dane. Funkcje zgłaszają typowane błędy
(`SignInFailure`, `PartialSyncFailure`) zamiast `StateError` z gotowym tekstem. Regułę sprawdza
`mobile/test/architecture_test.dart`.

Lokalna baza Drift jest pamięcią podręczną i kolejką zmian offline. Do pierwszego publicznego
wydania aplikacji zmiana schematu może odtworzyć bazę od zera zamiast migrować dane. Kolejka
synchronizacji przechowuje typ encji, jej identyfikator, operację i status w osobnych,
indeksowanych kolumnach; JSON w `payload` zawiera tylko dane wysyłane do API. Plany, historia
i sesje mają osobne kolumny dla pól, po których aplikacja filtruje, sortuje lub łączy wiersze;
treść planu i geometria tablicy pozostają dokumentem JSON. Lokalny schemat nie wpływa na bazę
backendu, a kontraktem między nimi jest wyłącznie REST API.

Operacja w kolejce ma status `pending`, `conflict` albo `failed`. Synchronizacja wysyła operacje
w kolejności zapisu, a błąd klasyfikuje według przyczyny. Brak sieci, przekroczenie czasu, 401,
429 i 5xx przerywają przebieg i zostawiają operację do ponowienia. 409 oznacza konflikt, który
rozstrzyga użytkownik. Pozostałe odpowiedzi 4xx i uszkodzony wpis kolejki oznaczają operację jako
`failed`, bez blokowania innych encji; użytkownik może ją ponowić albo zachować zmianę tylko
lokalnie. Kolejne operacje tej samej encji, a także wpisy historii planu, który jeszcze nie trafił
na serwer, czekają, żeby zachować kolejność. Wpis historii wysyła wykonaną wersję planu. Jeśli
plan miał w chwili treningu niewysłane zmiany, wersję ustala dopiero wysyłka, po tych zmianach.

Pełna synchronizacja najpierw wysyła zmiany, a potem pobiera dane. Gdy odpowiedź na wysłaną
zmianę zginęła, a pobieranie zdążyło dodać utworzony na serwerze plan lub wpis historii jako drugi
wiersz, ponowienie z tym samym kluczem idempotencji przejmuje ten wiersz zamiast tworzyć
duplikat. Plany, których serwer już nie zwraca (usunięte na innym urządzeniu albo przez
administratora), znikają z urządzenia razem z historią, chyba że mają niewysłane zmiany.
Historia planu wbudowanego trafia do jednej prywatnej kopii, używanej ponownie, dopóki trenuje
się na niej tak samo jak na oryginale.

Backend przyjmuje równoległe żądania z tym samym kluczem idempotencji. Gdy oba przejdą
sprawdzenie klucza, unikalny klucz w bazie odrzuca drugi zapis. Usługa wycofuje wtedy transakcję
i zwraca wynik zapisany przez pierwsze żądanie, tak jak przy zwykłym ponowieniu.

Aplikacja przechowuje tylko refresh token, w bezpiecznym magazynie platformy. Token dostępu
pobiera przy pierwszym żądaniu, a równoległe żądania z odpowiedzią 401 współdzielą jedno
odświeżenie, bo backend zużywa refresh token przy pierwszym użyciu. Start bez sieci nie wylogowuje;
sesję kończy dopiero odrzucenie refresh tokenu przez backend (401 lub 422).

Wylogowanie unieważnia refresh token na backendzie, jeśli jest połączenie, zawsze usuwa go
z bezpiecznego magazynu i w jednej transakcji czyści dane użytkownika: prywatne plany, historię, sesje, szkice, kolejkę, ulubione,
ostatnio wybrany plan i profil Google. Zostają ustawienia urządzenia (motyw, dźwięk, wybrana tablica) oraz
publiczny cache tablic i planów wspólnych. Gdy kolejka zawiera niewysłane zmiany, aplikacja przed
wylogowaniem pyta, czy je zsynchronizować, porzucić, czy anulować wylogowanie. Plany utworzone
lokalnie przed pierwszym logowaniem trafiają na konto, na które użytkownik się zaloguje.

Lokalne dane są przypisane do konta. Aplikacja odczytuje identyfikator użytkownika (`sub`)
z tokenu dostępu bez sprawdzania podpisu, bo token przychodzi prosto z backendu przez TLS i służy
tylko do rozróżnienia danych na urządzeniu. Zapisuje go razem z danymi użytkownika, więc
wylogowanie usuwa też przypisanie. Gdy sesja wygaśnie bez wylogowania i zaloguje się inne konto,
aplikacja w jednej transakcji usuwa dane poprzedniego konta, zanim cokolwiek wyśle, i informuje
o tym w komunikacie po zalogowaniu. Na czas logowania kolejka synchronizacji jest wstrzymana,
żeby nie wysłać danych na nowe konto przed tym sprawdzeniem. To samo sprawdzenie wykonuje się przy
starcie z zapisaną sesją, o ile token dostępu udało się pobrać. Dane bez przypisania (utworzone
przed pierwszym logowaniem albo po wylogowaniu) trafiają na konto, które zaloguje się jako
pierwsze. Jeśli przypisania nie da się zapisać, przy logowaniu ani przy starcie, aplikacja kończy
sesję, zamiast wysyłać dane bez przypisania.

Po zalogowaniu aplikacja zapisuje nazwę, e-mail i adres zdjęcia wybranego konta Google, które
zwraca `google_sign_in`, i pokazuje je w profilu oraz na ekranie startowym. Profil jest danymi
konta na urządzeniu: zapisuje się po przypisaniu danych i znika przy wylogowaniu. Backend go nie
dostaje i nadal zna konto tylko po `sub`. Przywrócona sesja nie pyta Google ponownie, więc zmiana
nazwy lub zdjęcia pojawia się po kolejnym logowaniu, a sesja sprzed zapisywania profilu pokazuje
„Konto Google”. Zdjęcie pobiera się z adresu Google; bez sieci widać pierwszą literę nazwy.

### Logi i obserwowalność

API loguje wyłącznie na stdout. Lokalnie jest to tekst, a na Railway (`LOG_FORMAT=json`) jeden obiekt JSON
na linię z polami `timestamp`, `level`, `logger` i `message`. Traceback jest częścią `message`, więc wyjątek
to jeden wpis. Logi uvicorna przechodzą przez ten sam handler: domyślnie część z nich trafia na
stderr, a Railway oznacza stderr jako błąd. Format zapewnia biblioteka standardowa, bez nowej zależności.

Logi z Railway wysyła do Grafana Cloud (plan Free) osobna usługa Locomotive w przypiętej wersji. Aplikacja nie
zna Grafany i nie wysyła do niej niczego sama.

Do potwierdzenia przed uruchomieniem drenu:

- Grafana Cloud zamiast własnych usług Loki i Grafana na Railway. Nie wymaga utrzymania ani wolumenu,
  ale logi, w tym adresy IP, trafiają do zewnętrznego dostawcy.
- Token Railway z dostępem szerszym niż jeden projekt w usłudze Locomotive, czyli w kodzie innej firmy.
- Wysyłanie logów HTTP z brzegu Railway: dają czasy odpowiedzi, ale zawierają adres IP i `User-Agent`.
- Zakres: na początek tylko usługa `api`, bez panelu i PostgreSQL.

Komunikaty mają stałą frazę i pary `klucz=wartość`, które Loki rozbija przy zapytaniu. Dashboard zawiera
tylko agregaty, bez treści logów. Błędy bazy nie zawierają wartości parametrów zapytań. Konfiguracja
i zapytania są w `docs/observability/logging.md`.

### Uruchamianie lokalne i Railway

Dla POC używamy przepływu `feature -> PR do main`, bez osobnej gałęzi `dev`. CI uruchamia się
dla PR-ów do `main` i pushów na `main`. Po zielonym CI dla pusha wdrażamy do jednego środowiska
`development` na Railway. GitHub używa środowiska o tej samej nazwie, z tokenem projektu
ograniczonym do tego środowiska i adresem API do testu `/health`. PR nie uruchamia wdrożenia.
SonarQube Cloud analizuje `main` i PR-y do `main`, zgodnie z ograniczeniami planu Free.
CI czeka na przetworzenie raportu i wynik Quality Gate. Błąd, odrzucony gate lub przekroczenie
limitu oczekiwania kończy CI niepowodzeniem i blokuje wdrożenie.

Lokalny `make boot` buduje oba obrazy i uruchamia panel, API oraz PostgreSQL w Docker Compose.
API czeka na gotowość bazy, wykonuje migracje i dopiero potem rozpoczyna obsługę żądań.
Wolumen bazy pozostaje po `make down`. Alternatywny `make dev` uruchamia backend na hoście
z automatycznym przeładowaniem, a bazę pozostawia w Compose.

Railway uruchamia sam obraz backendu; PostgreSQL jest osobną usługą, wskazaną przez `DATABASE_URL`.
Migracje na Railway wykonuje polecenie pre-deploy, przed przełączeniem ruchu. Lokalnego Compose
nie używamy jako konfiguracji wdrożenia na Railway.

Panel ma osobny Dockerfile `admin/Dockerfile` z kontekstem katalogu głównego repozytorium.
Rootowy `.dockerignore` wyklucza sekrety, środowiska Pythona i pliki lokalne z kontekstu budowy.
CI sprawdza panel w dodatkowym jobie `admin-check`, buduje oba obrazy i analizuje oba raporty
pokrycia w Sonarze. Dotychczasowe wymagane nazwy jobów pozostają bez zmian. Obecny deploy
GitHub nadal dotyczy tylko API; osobna usługa panelu na Railway będzie konfigurowana po testach
lokalnych i przeglądzie. Ten sprint nie wykonuje wdrożenia do Railway.
