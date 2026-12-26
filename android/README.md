# T2S+ na Androida • 0.1.0-alpha01

Eksperymentalna aplikacja dla Androida 10 i nowszych. Obsługa USB i dokładność temperatur wymagają weryfikacji na telefonie z kamerą. Odczyty służą do testowania aplikacji.

## Pierwsze uruchomienie

1. W trybie **DEMO** dotknij płytki, żeby przesunąć punkt pomiarowy. Z menu **Punkt** wybierz linię lub obszar i przeciągnij palcem po obrazie.
2. Pierwsza liczba pokazuje odczyt punktu albo średnią zaznaczenia. MIN i MAX dotyczą całego obrazu w trybie punktowym, a w pozostałych trybach dotyczą zaznaczenia. Kolorowe kółka zawsze pokazują ekstrema całej klatki.
3. Wybierz paletę. W **Opcjach** możesz zablokować skalę, ukryć znaczniki albo ustawić alarm wizualny. Wykres pokazuje ostatnie 120 próbek odczytu.
4. **Zapisz** eksportuje PNG lub macierz CSV 192 × 256 do Pobranych. **Nagraj MP4** zapisuje kolorowy podgląd H.264 bez dźwięku. Pauza, zmiana źródła lub wyjście z aplikacji kończy nagranie. Nazwy plików oznaczają symulację (DEMO_C), surowe wartości (RAW) lub szacowane stopnie Celsjusza (EST_C).

## Próba USB-C

Podłącz przez USB OTG model 1514:0001 lub 04b4:0100. Dotknij **USB-C** i udziel dostępu do kamery i urządzenia USB. Aplikacja używa [UVCAndroid](https://github.com/shiyinghan/UVCAndroid), wybiera YUY2 256 × 196 przy 25 Hz i wysyła Zoom Absolute 0x8020 oraz 0x8004. Sprawdź, czy podgląd RAW reaguje na zmianę sceny. Przy błędzie aplikacja usuwa obraz. Symulację można włączyć ponownie w menu **Źródło**.

Po rozgrzaniu ustaw emisyjność. Wypełnij cały kadr jednolitą powierzchnią o znanej temperaturze i wybierz **Opcje → Kalibracja USB**. Do zatwierdzenia utrzymuj kamerę nieruchomo. Sprawdź wynik na drugiej powierzchni o znanej temperaturze. Powtórz kalibrację po ponownym połączeniu.

Kalibracja wykorzystuje pojedynczą klatkę odniesienia i współczynniki fabryczne. Zakłada 20 °C powietrza i odbicia, 50% wilgotności oraz 1 m odległości. Nie używa zapisanej kalibracji Maca. Klatki z niepoprawnymi danymi lub wynikami poza zakresem −20…120 °C są pomijane. Pełny algorytm migawki NUC, zakres wysoki, wiele obiektów jednocześnie, śledzenie i nakładka RGB pozostają w wersji macOS.

## Budowanie

Wymagane są JDK 17 i Android SDK 35. Ustaw ANDROID_HOME lub wskaż sdk.dir w local.properties. W katalogu android uruchom

```sh
./gradlew assembleDebug testDebugUnitTest lintDebug
adb install -r build/outputs/apk/debug/T2S-debug.apk
```

Testy JVM wykorzystują dane syntetyczne. Sprawdzenie USB, nagrania i eksportu wymaga urządzenia. Model radiometryczny pochodzi z ThermalDecoder.swift oraz [IR-Py-Thermal](https://github.com/diminDDL/IR-Py-Thermal). Obowiązuje [GPLv3](../LICENSE) i [informacja o kodzie źródłowym](../LICENSE-irpythermal.txt).
