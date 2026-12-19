# Chwytak – aplikacja mobilna (Flutter)

Frontend Android/iOS zintegrowany z obecnym API FastAPI (`/api/v1`). Aplikacja obsługuje Beastmaker 1000 i Beastmaker 2000, interaktywny wybór chwytów, niezależne ustawienia lewej i prawej ręki oraz palców dla każdego chwytu, lokalne plany i historię wykonań.

## Wymagania

- Flutter SDK zgodny z constraintem w `pubspec.yaml` (Dart jest dołączony do Fluttera);
- Android Studio z Android SDK i emulatorem lub urządzenie Android;
- macOS + Xcode do kompilowania na iOS. Budowania iOS nie wykonuje się na Windows.

## Pierwsze przygotowanie na Windows

W PowerShell przejdź do katalogu `mobile/`:

```powershell
if (-not (Test-Path config/dev.json)) { Copy-Item config/dev.example.json config/dev.json }
flutter pub get
dart run build_runner build
dart format lib test
flutter analyze
flutter test --coverage
```

Repozytorium zawiera projekty `android/` i `ios/` oraz `pubspec.lock`. Po sklonowaniu pomiń skrypt `bootstrap_native.ps1`, który służy do tworzenia obu projektów od zera.

`build_runner` generuje lokalnie kod Drift oraz modele `freezed` z serializacją JSON (`*.g.dart`, `*.freezed.dart`). Git ignoruje te pliki. Po zmianie tabel lub modeli ponownie uruchom `dart run build_runner build`.

## Konfiguracja i uruchomienie

Przykładowy plik `config/dev.json` jest lokalną konfiguracją (powinien pozostać poza Gitem):

```json
{
  "API_BASE_URL": "http://10.0.2.2:8000",
  "GOOGLE_SERVER_CLIENT_ID": "YOUR_WEB_OAUTH_CLIENT_ID.apps.googleusercontent.com",
  "GOOGLE_IOS_CLIENT_ID": ""
}
```

Uruchomienie emulatora Android:

```powershell
flutter run -d emulator-5554 --dart-define-from-file=config/dev.json
```

`10.0.2.2` to adres hosta widoczny z emulatora Android. Na fizycznym telefonie użyj LAN IP komputera. Lokalny HTTP jest przeznaczony wyłącznie do developmentu; produkcyjny backend powinien korzystać z HTTPS.

`GOOGLE_SERVER_CLIENT_ID` musi być **Web application OAuth Client ID** z Google Cloud Console (nie Android OAuth Client ID i nie Client Secret). Backend weryfikuje `aud` tokenu względem `GOOGLE_CLIENT_ID`, dlatego wpisz dokładnie tę samą wartość do pliku `backend/.env` jako `GOOGLE_CLIENT_ID`. Client Secret nigdy nie trafia do aplikacji mobilnej.

### Konfiguracja Google Sign-In na Androidzie

1. W Google Cloud Console utwórz OAuth Client ID typu **Web application**. Skopiuj jego Client ID do `GOOGLE_SERVER_CLIENT_ID` w `mobile/config/dev.json` i do `GOOGLE_CLIENT_ID` w `backend/.env`.
2. Utwórz również OAuth Client ID typu **Android**. Jako nazwę pakietu wpisz `pl.floressek.chwytak` (to `applicationId` generowany przez `mobile/tool/bootstrap_native.ps1`).
3. Wygeneruj SHA-1 certyfikatu debugowania z katalogu `mobile/android`:

   ```powershell
   .\gradlew signingReport
   ```

   W Google Cloud Console dodaj SHA-1 z wariantu `debug` do Android OAuth Client. Przed publikacją dodaj też SHA-1 certyfikatu release / Play App Signing.
4. Zrestartuj backend po zmianie `GOOGLE_CLIENT_ID`, a następnie uruchom aplikację ponownie z `--dart-define-from-file=config/dev.json`.

Typowe źródła błędu `Google Sign-In`: Web Client ID nie ustawiony albo inny na backendzie i w aplikacji, zła nazwa pakietu, brak SHA-1 dla certyfikatu, którym podpisano aplikację. Dla iOS ustaw osobny `GOOGLE_IOS_CLIENT_ID` i skonfiguruj URL scheme (`REVERSED_CLIENT_ID`) zgodnie z ustawieniami OAuth dla aplikacji iOS.

## Aktualny przepływ aplikacji

- Na ekranie **Treningi** dotknij ikony zakładki na karcie lub w szczegółach planu, aby dodać go do **Ulubionych**. Ulubione są zapisane na tym urządzeniu i działają bez logowania.
- Przycisk obok wyszukiwarki rozwija filtry **Moja tablica** i **Do 15 min**. Drugi filtr uwzględnia planowany czas rozgrzewki i przerw.
- Po ostatnim etapie zobaczysz podsumowanie planu. Liczby serii i powtórzeń wynikają z planu, również gdy pominięto część etapów. Wybierz **Zapisz w historii**, aby potwierdzić wykonanie.
- Logowanie: `google_sign_in` otrzymuje Google ID token; backend wymienia go na access/refresh token Chwytaka. Refresh token jest przechowywany przez `flutter_secure_storage`; access token pozostaje w pamięci procesu. Nazwa, e-mail i zdjęcie konta Google są zapisywane tylko na urządzeniu i pokazywane w profilu oraz na ekranie startowym; wylogowanie je usuwa.
- Katalog: po zalogowaniu aplikacja stronicuje `GET /hangboards` i `GET /workouts` aż do pobrania wszystkich wyników. Odrębne błędy endpointów nie blokują pozostałych zasobów. Dla dwóch wspieranych tablic aplikacja zapisuje lokalnie najnowszą opublikowaną geometrię, klasyfikację i numer wersji; korzysta z podpisanego `image_url` z backendu, a po jego wygaśnięciu lub offline wraca do wbudowanego zdjęcia.
- Edycja: aplikacja wysyła nową wersję prywatnego planu przez `POST /workouts/{id}/versions`; nagłówek `If-Match` wskazuje aktywną wersję bazową.
- W edytorze dotknij palców na rysunku dłoni, żeby przypisać je do chwytu. Każdą rękę można wyłączyć osobno.
- Edytor zapisuje niezapisane zmiany jako szkic na tym urządzeniu. Po ponownym otwarciu edytora szkic wraca, a zapisanie planu go usuwa.
- Przycisk **Rozpocznij trening** uruchamia lokalny timer. Obróć telefon poziomo, żeby powiększyć zegar. Podczas odliczania ekran pozostaje włączony. Przycisk **+15 s przerwy** wydłuża tylko bieżący odpoczynek.
- Przed zwisem usłyszysz krótkie sygnały w ostatnich trzech sekundach rozgrzewki lub przerwy. Wyższy ton oznacza początek zwisu, a dwa opadające tony oznaczają odpoczynek lub koniec planu. Przy krótkiej przerwie pierwszeństwo ma sygnał końca zwisu. Ikona głośnika włącza lub wycisza sygnały na tym urządzeniu.
- Wyjście z ekranu treningu lub przełączenie aplikacji w tło zatrzymuje odliczanie. **Wznów trening** na ekranie głównym kontynuuje ostatnią przerwaną sesję. Po zakończeniu potwierdź zapis wykonania w historii.
- Wideo: `GET /workouts/{id}/video?version=N` zwraca krótkotrwały podpisany URL z Cloudflare R2. `video_player` odtwarza zasób bezpośrednio z sieci; aplikacja nie zapisuje filmu jako lokalnego pliku.

## Offline i synchronizacja

- Plany, katalog tablic, zdjęcia oraz historia wykonań są dostępne lokalnie przez SQLite/Drift. W trakcie treningu lokalnie zapisywany jest też stan sesji (etap, seria, powtórzenie i deadline timera), aby dało się wznowić trening po przerwaniu aplikacji.
- Ostatnio wybrany plan jest pamiętany lokalnie.
- Do pierwszego wydania zmiana wersji schematu lokalnej bazy usuwa jej zawartość i tworzy tabele od nowa. Tablice i plany wbudowane wracają z katalogu aplikacji, a dane z serwera po zalogowaniu i synchronizacji.
- Nowe i zmienione prywatne plany trafiają do kolejki `sync_operations` jako operacje `upsert`, a usunięcia jako `delete`.
- Ręcznie potwierdzone wykonanie trafia do lokalnej historii i kolejki jako `workout_execution`. Czeka, aż jego plan trafi na serwer, i zapisuje wykonaną wersję planu. Wykonanie planu wbudowanego trafia do jednej prywatnej kopii tego planu, a nie do nowej kopii przy każdym treningu.
- Zapis danych lokalnych i odpowiadającego wpisu kolejki Outbox jest atomowy w jednej transakcji SQLite.
- `SyncCoordinator` wysyła oczekujące operacje po każdej lokalnej zmianie i po przywróceniu łączności. Ponowienia używają trwałego `Idempotency-Key`. Pełna synchronizacja najpierw wysyła zmiany, potem pobiera dane; plany usunięte na serwerze znikają też z urządzenia.
- Brak sieci i błędy serwera zostawiają operację do ponowienia. Zmiana odrzucona przez API (4xx) albo uszkodzony wpis kolejki trafia do „Odrzucone przez serwer” w profilu i nie blokuje pozostałych zmian. Można ją tam wysłać ponownie albo zachować tylko lokalnie.
- W przypadku konfliktu wersji aplikacja zatrzymuje daną operację i pozwala użytkownikowi zachować lokalną wersję jako kolejną wersję albo przyjąć aktualną wersję serwerową.
- Start aplikacji bez sieci nie wylogowuje; sesja kończy się dopiero, gdy backend odrzuci refresh token.
- Wylogowanie usuwa z urządzenia dane konta: prywatne plany, historię, sesje, szkice, kolejkę, ulubione i ostatni plan. Zostają motyw, dźwięk, wybrana tablica oraz tablice i plany wspólne. Gdy w kolejce są niewysłane zmiany, aplikacja najpierw proponuje synchronizację.
- Dane na urządzeniu należą do konta, które ostatnio się logowało. Jeśli sesja wygaśnie i zaloguje się inne konto, aplikacja usuwa dane poprzedniego konta, zanim cokolwiek wyśle, i informuje o tym po zalogowaniu. Dane utworzone bez logowania trafiają na pierwsze konto, które się zaloguje.
- Backend zwraca tylko opublikowane tablice; aplikacja cache'uje ich najnowszą geometrię i klasyfikację, zachowując zdjęcie lokalne jako awaryjny wariant offline. Klasyfikacja `UNKNOWN` nie jest automatycznie zgadywana.
- Plik `backend/data/hangboards/catalog.draft.json` jest szkicem do panelu administratora, a nie automatycznym seedem bazy produkcyjnej. Przed synchronizacją planów administrator musi opublikować obie tablice. Beastmaker 2000 ma 16 chwytów z `type: null`; trzeba je sklasyfikować w panelu przed publikacją. Backend odrzuca plan odnoszący się do nieopublikowanej wersji tablicy (422), więc taka zmiana trafia do odrzuconych. Po publikacji tablicy można ją wysłać ponownie z profilu.

## Zmiana backendu wymagana przez synchronizację

Dodano migrację Alembic `7a9c2f4d1e10_add_mobile_sync_idempotency`. Przed pierwszym uruchomieniem nowej aplikacji na backendzie wykonaj z katalogu `backend/`:

```powershell
uv run alembic upgrade head
```

Zmiana dodaje klucze idempotencji do tworzenia planów, dodawania wersji i zapisywania wykonań. Dzięki temu utrata odpowiedzi HTTP i ponowienie żądania nie powinny tworzyć duplikatów. `If-Match` na `POST /workouts/{id}/versions` zapobiega cichemu nadpisywaniu nowszej wersji przez nieaktualny klient.

## Secrety i bezpieczeństwo

Nie umieszczaj w Flutterze ani `dev.json`, ani `--dart-define`: Cloudflare API Token, Cloudflare Account Secret, Google OAuth Client Secret, prywatnego klucza JWT ani klucza podpisującego. Wszystkie takie sekrety pozostają na backendzie. `dev.json` i wartości `--dart-define` są konfiguracją publiczną i da się je odzyskać z APK/IPA. W repozytorium commituj wyłącznie `config/dev.example.json`.

## Ograniczenia aktualnego MVP

- Interaktywne obszary są wstępnie dopasowane do dostarczonych zdjęć. Warto zweryfikować precyzyjne granice na rzeczywistym ekranie telefonu przed traktowaniem ich jako dokładnej miary chwytu.
- Backend dopuszcza obecnie maksymalnie jeden wybrany chwyt na jedną rękę w danej serii. Możliwa jest konfiguracja dwóch różnych chwytów równocześnie: jednego dla lewej i jednego dla prawej ręki. Aplikacja waliduje tę regułę przed zapisem.
- Filmy wymagają połączenia z internetem; nie są cache'owane ani dostępne offline.
- Bieżące sesje treningowe pozostają lokalne; nie są wysyłane do backendu jako osobny typ danych. Do historii trafia dopiero wykonanie potwierdzone po zakończeniu całego planu.
- Wspólne treningi na żywo/WebSocket pozostają poza MVP.

## Testy

```powershell
flutter analyze
flutter test --coverage
```

Przed pierwszym testem wygeneruj kod (Drift, `freezed`, `json_serializable`) poleceniem `dart run build_runner build`.
