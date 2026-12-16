# Chwytak – poprawki logowania, synchronizacji i wykonywania treningu

Ta paczka jest nakładką na istniejący projekt. Rozpakuj ją do katalogu repozytorium i zezwól na nadpisanie wskazanych plików. Nie zawiera katalogów `android/` ani `ios/`, więc nie usuwa lokalnej konfiguracji natywnej.

## Zmiany

- Google Sign-In korzysta z API `google_sign_in` 7.x, pobiera Google ID token i wymienia go na tokeny backendu Chwytaka. Komunikaty błędów rozróżniają m.in. błędną konfigurację OAuth i błąd backendu.
- Synchronizacja pobiera wszystkie strony katalogu chwytotablic i treningów. Błąd jednego zasobu nie blokuje pobrania pozostałych. Aktualizowana jest opublikowana geometria, klasyfikacja, numer wersji i podpisany URL zdjęcia.
- Zdjęcie z backendu jest wyświetlane online; po wygaśnięciu podpisanego URL lub przy braku sieci aplikacja wraca do zdjęcia wbudowanego.
- Trening ma ekran przygotowania i aktywny timer. Aplikacja automatycznie przechodzi przez rozgrzewkę, zwisy, przerwy między powtórzeniami, seriami i ćwiczeniami. Dostępne są pauza, wznowienie i pominięcie etapu; przejścia dają sygnał haptyczny.
- Stan aktywnej sesji jest zapisywany lokalnie. Po przerwaniu aplikacji trening można wznowić od zapisanego etapu.
- Zapis wykonania do historii jest lokalny i kolejkowany do synchronizacji. Identyfikator sesji jest używany jako stabilny identyfikator wykonania, aby ponowienie zapisu nie tworzyło duplikatu.
- Zachowano zgodność z dotychczasową wartością JSON palca `index`.

## Wymagana konfiguracja Google

W `mobile/config/dev.json` ustaw `GOOGLE_SERVER_CLIENT_ID` jako **Web application OAuth Client ID**. Ta sama wartość musi być ustawiona na backendzie jako `GOOGLE_CLIENT_ID`. Nie wpisuj Client Secret do aplikacji mobilnej.

Na Androidzie utwórz też OAuth Client typu Android dla pakietu `pl.floressek.chwytak` i dodaj SHA-1 certyfikatu, którym podpisana jest aplikacja (dla developmentu: wynik `gradlew signingReport`). Dla iOS ustaw `GOOGLE_IOS_CLIENT_ID` i URL scheme `REVERSED_CLIENT_ID`.

## Aktualizacja i testy

Z katalogu `mobile/`:

```powershell
flutter pub get
dart format lib test
flutter analyze
flutter test
flutter run --dart-define-from-file=config/dev.json
```

W tej sesji nie było dostępnego Flutter SDK, więc nie uruchomiono tutaj `flutter analyze` ani `flutter test`. Pliki testów dotyczą mapowania opublikowanych tablic, timera oraz zgodności modelu palców. Nie zmieniono schematu Drift; jeśli lokalny plik `app_database.g.dart` nie istnieje, wygeneruj go poleceniem:

```powershell
dart run build_runner build --delete-conflicting-outputs
```
