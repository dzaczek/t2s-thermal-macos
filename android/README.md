# T2S+ na Androida • 0.1.0-alpha01

**Nietestowana sprzętowo alpha.** Eksperymentalna aplikacja dla Androida 10 i nowszych. Obsługa USB i dokładność temperatur wymagają weryfikacji na telefonie z kamerą. Odczyty służą do testowania aplikacji.

## Pierwsze uruchomienie

1. W trybie **DEMO** dotknij płytki, żeby przesunąć punkt pomiarowy. Z menu **Punkt** wybierz linię lub obszar i przeciągnij palcem po obrazie.
2. Pierwsza liczba pokazuje odczyt punktu albo średnią zaznaczenia. MIN i MAX dotyczą całego obrazu w trybie punktowym, a w pozostałych trybach dotyczą zaznaczenia. Kolorowe kółka zawsze pokazują ekstrema całej klatki.
3. Wybierz paletę. W **Opcjach** możesz zablokować skalę, ukryć znaczniki albo ustawić alarm wizualny. Wykres pokazuje ostatnie 120 próbek odczytu.
4. **Zapisz** eksportuje PNG lub macierz CSV 192 × 256 do Pobranych. **Nagraj MP4** zapisuje kolorowy podgląd H.264 bez dźwięku. Pauza, zmiana źródła lub wyjście z aplikacji kończy nagranie. Nazwy plików oznaczają symulację (DEMO_C), surowe wartości (RAW) lub szacowane stopnie Celsjusza (EST_C).

## Próba USB-C

Podłącz przez USB OTG model 1514:0001 lub 04b4:0100. Dotknij **USB-C** i udziel dostępu do kamery i urządzenia USB. Aplikacja używa [UVCAndroid](https://github.com/shiyinghan/UVCAndroid), wybiera YUY2 256 × 196 przy 25 Hz i wysyła Zoom Absolute 0x8020 oraz 0x8004. Sprawdź, czy podgląd RAW reaguje na zmianę sceny. Przy błędzie aplikacja usuwa obraz. Symulację można włączyć ponownie w menu **Źródło**.

### NUC i kalibracja temperatury

1. **NUC uruchamia się automatycznie.** Trzymaj kamerę nieruchomo i skieruj ją na scenę z kontrastem cieplnym, np. kubek ciepłej wody na chłodnym stole. Nie zasłaniaj obiektywu. Aplikacja porównuje pola 16 × 16, uśrednia 5–15 stabilnych klatek zamkniętej migawki i wymaga trzech klatek potwierdzających jej otwarcie. Przy niepowodzeniu pozostaje RAW. Zmień scenę i dotknij komunikatu NUC.
2. Po rozgrzaniu sprawdź zmianę temperatury sensora od ostatniego NUC. Od **1 °C** aplikacja zaleca powtórzenie, od **2 °C** wyświetla pilne ostrzeżenie. Dotknij paska NUC, aby wykonać korekcję. Zatrzyma to nagrywanie i wyczyści wykres. Przy aktywnym ostrzeżeniu nowa kalibracja temperatury jest blokowana.
3. Po udanym NUC obraz RAW przedstawia różnicę względem migawki. Ustaw emisyjność, skieruj **środek kadru** na jednolitą powierzchnię o znanej temperaturze i wybierz **Opcje → Kalibracja USB**. Utrzymuj kamerę nieruchomo. Sprawdź wynik na drugiej powierzchni. Powtórz kalibrację po ponownym połączeniu.

Kalibracja jednopunktowa wykorzystuje centralne 8 × 8 pikseli po korekcji migawki, filtrze 5 × 5 i ograniczonej naprawie wadliwych pikseli. Model wykorzystuje współczynniki fabryczne. Zakłada 20 °C powietrza i odbicia, 50% wilgotności oraz 1 m odległości. Nie używa zapisanej kalibracji Maca. Klatki z niepoprawnymi danymi lub wynikami poza zakresem −20…120 °C są pomijane. Kalibracja dwupunktowa, zakres wysoki, wiele obiektów jednocześnie, śledzenie i nakładka RGB pozostają w wersji macOS.

## Budowanie

Wymagane są JDK 17 i Android SDK 35. Ustaw ANDROID_HOME lub wskaż sdk.dir w local.properties. W katalogu android uruchom

```sh
./gradlew assembleDebug testDebugUnitTest lintDebug
adb install -r build/outputs/apk/debug/T2S-debug.apk
```

Testy JVM wykorzystują dane syntetyczne. Sprawdzenie USB, nagrania i eksportu wymaga urządzenia. Model radiometryczny pochodzi z ThermalDecoder.swift oraz [IR-Py-Thermal](https://github.com/diminDDL/IR-Py-Thermal). Obowiązuje [GPLv3](../LICENSE) i [informacja o kodzie źródłowym](../LICENSE-irpythermal.txt).
