# Zdjęcia i mapy chwytów hangboardów

Aplikacja obsługuje obecnie Beastmaker 1000 i Beastmaker 2000. Zdjęcia przekazane w rozmowie projektowej są przechowywane jako lokalne zasoby Fluttera:

- `beastmaker_1000.jpg`
- `beastmaker_2000.jpg`

`BoardMap` wyświetla `Image.asset`, a `CustomPainter` rysuje przezroczystą warstwę obszarów dotykowych. Zdjęcia nie wymagają internetu i nie są pobierane przy wyświetlaniu.

## Geometria chwytów

- Każdy chwyt ma stabilny `holdId`.
- `left`, `top`, `width` i `height` są znormalizowane do zakresu 0–1 względem źródłowego zdjęcia.
- `polygon` może opisać nieregularny obszar, również we współrzędnych 0–1.
- `BoardMap` uwzględnia proporcje właściwego zdjęcia, także w trybie kompaktowym.
- Obecne pola są orientacyjnymi obszarami dotykowymi dopasowanymi na podstawie zdjęć. Nie są oficjalną numeracją producenta i wymagają ręcznej kalibracji na emulatorze oraz telefonie. `isVerified` pozostaje `false`.

## Dodanie kolejnej tablicy

1. Dodaj plik obrazu do `assets/boards/` i zadeklaruj go w `pubspec.yaml`.
2. Wylicz `photoAspectRatio` z wymiarów obrazu.
3. Dodaj stabilne identyfikatory chwytów i znormalizowane pola dotykowe w `board_catalog.dart`.
4. Zaktualizuj testy mapy i katalogu.
5. Zweryfikuj położenie każdego celu dotykowego na urządzeniu.
6. Ustaw `isVerified: true` dopiero po przeprowadzeniu kalibracji.

## Prawa do zdjęć

Pliki pochodzą ze zdjęć przekazanych do projektu przez użytkownika. Samo przekazanie pliku do prac programistycznych nie jest dowodem posiadania praw do jego komercyjnej dystrybucji. Przed publicznym wydaniem aplikacji należy potwierdzić prawa do wykorzystania zdjęć lub zastąpić je materiałami własnymi albo objętymi odpowiednią licencją.
