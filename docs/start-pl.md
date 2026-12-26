# T2S+ Thermal Camera 1.6.3 Beta dla macOS

[Dokumentacja angielska](README.md) · [Pobierz aplikację](https://github.com/dzaczek/t2s-thermal-macos/releases/tag/v1.6.3-beta) · [Instrukcja pomiarów](kalibracja-v2.md) · [Karta do druku](testy-t2s.pdf)

## Pierwsze uruchomienie

1. Potrzebujesz macOS 14 lub nowszego oraz kamery Xinfrared / Xtherm
   T2S+ (`1514:0001`) lub T2S+_R (`04b4:0100`). Ten sam obraz DMG działa na Macach z procesorami Intel i
   Apple Silicon. Wszystkie trzy modele AI są w aplikacji. Do uruchomienia
   nie potrzebujesz Pythona, Xcode ani Homebrew.
2. Z wydania pobierz obraz DMG i `SHA256SUMS.txt` do wspólnego folderu.
   W Terminalu w tym folderze wykonaj `shasum -a 256 -c SHA256SUMS.txt`.
   Prawidłowy wynik to `OK`.
3. Zamknij poprzednią wersję, przeciągnij aplikację z DMG do folderu
   Aplikacje i wysuń obraz dysku. Podłącz kamerę i uruchom program z Aplikacji.
   Na każdym Macu zezwól na dostęp do kamery. Rozszerzenie kamery wirtualnej
   jest opcjonalne.
4. Zostaw **Standard** i zakres do 120°C. Podczas NUC trzymaj kamerę
   nieruchomo. W kadrze powinny być obiekty o różnych temperaturach.
   Migawka zamknie się na chwilę. Gdy nie uda się wykryć jej ruchu,
   powtórz procedurę skrótem **⌘R**.
5. Po rozgrzaniu wykonaj NUC i skalibruj odczyt przez **⌘K**. Skieruj
   środek kadru na dużą matową powierzchnię. Wpisz niezależnie zmierzoną
   temperaturę tej powierzchni. Sprawdź wynik na innym obiekcie.

**Po aktualizacji z 1.6.1 powtórz kalibrację zwykłego zakresu.** Program
uwzględnia teraz temperaturę matrycy i pomija poprzednie poprawki dla
tego zakresu. Podczas zmiany egzemplarza kamery użyj **Camera → Reset
Calibration for This Range** i powtórz pomiary w każdym używanym zakresie.

## Który silnik wybrać

**Standard** korzysta z metadanych fabrycznych. Obsługuje osobną emisyjność
obiektów. Wysoki zakres do 450°C wymaga kalibracji dwupunktowej **⇧⌘K**.
Dwa punkty muszą różnić się o co najmniej 5°C. Wybierz punkty obejmujące
badane temperatury i sprawdź niezależny trzeci punkt.

**Empirical** działa eksperymentalnie dla jednego materiału, położenia
kamery i otoczenia. Zatrzymaj nagrywanie, zdjęcia poklatkowe i logowanie.
W **Camera → Temperature Engine → Build Five-Point Profile…** podaj kolejno
trzy rosnące temperatury i dwie kontrolne, po jednej wewnątrz każdego
przedziału. Zostaw co najmniej 6°C między głównymi punktami i 3°C od
punktu kontrolnego do sąsiednich wzorców. W każdym kroku utrzymuj jednolity
cel w środku kadru przez co najmniej 15 klatek. Aplikacja analizuje 9 × 9
pikseli. Wpisuj własne wyniki pomiaru, również gdy odbiegają od podpowiedzi.

- **Verify Current Profile…** pozwala sprawdzić kolejny cel. Błąd większy
  niż 2°C usuwa profil i przywraca Standard. Wynik w granicach progu nie
  potwierdza dokładności całego zakresu.
- Szrafowanie oznacza brak wiarygodnego odczytu. Komórki CSV pozostaną
  puste. Dla niepełnej klatki program ukrywa globalne minimum i maksimum.
- NUC, zmiana zakresu, wyłączenie IR lub zamknięcie aplikacji usuwa profil.
  Po zmianie materiału lub odległości trzeba zbudować nowy.

[Procedura porównania obu silników](kalibracja-v2.md) opisuje również
ograniczenia pomiaru. [Arkusz HTML](testy-t2s.html) można pobrać i otworzyć
lokalnie. Przed zamknięciem arkusza wyeksportuj wyniki do CSV.

## Oglądanie, pomiary i zapis

- **Inspection** ułatwia ustawienie kamery. **Electronics** udostępnia
  obiekty i rejestrację. **Analysis** rozwija wykres. **Presentation**
  powiększa podgląd. **Building** pomaga porównać temperatury przegród.
  Wyniki dla budynku zależą od temperatur powietrza, wilgotności i założeń
  modelu. Wymagają sprawdzenia w miejscu pomiaru.
- Kliknięcie tworzy punkt. Przeciąganie wyznacza obszar lub linię.
  **Shift** zamienia narzędzia na czas gestu. Wybierz obiekt odniesienia
  lub zapisz wartości początkowe do porównań ΔT.
- **View → AI Upscale ×2** oferuje SPAN i RLFN na żywo. SwinIR-light
  działa przy ręcznym zapisie zdjęcia. Sieci zmieniają obraz, a pomiary
  nadal pochodzą z matrycy 256 × 192. [Porównanie modeli](upscaling.md).
- W **Camera → Align RGB Camera… (Beta)** ustaw orientacje niezależnie.
  Przy nieruchomej kamerze i płaskim obiekcie sprawdź dopasowanie na
  punktach pominiętych w kalibracji. Zmiana głębokości może przesunąć
  kontury. [Instrukcje RGB](using.md#aligning-an-ordinary-camera-with-thermal-video-beta).
- **⌘S** zapisuje PNG i opcjonalnie macierz CSV, **⇧⌘R** włącza nagrywanie
  filmu, **⇧⌘O** otwiera folder wyników. Log CSV ma stałe kolumny.
  Po dodaniu obiektów uruchom log ponownie. Film zawiera gotowy obraz.
- **Camera → Save Radiometry Snapshot** zapisuje surowe dane i metadane.
  Plik może zawierać identyfikator urządzenia. Przed udostępnieniem
  sprawdź, czy można pokazać scenę i dane kamery.

## Kamera wirtualna i diagnostyka

Do pomiarów lokalnych rozszerzenie jest opcjonalne. Aby udostępnić obraz,
wybierz **Install / Manage Camera Extension… → Activate**, zatwierdź
rozszerzenie w ustawieniach macOS i wybierz **T2S+ Thermal Camera** jako
kamerę w komunikatorze. Transmisja może zawierać RGB, etykiety i wykresy.
Wyłącz **Camera → Publish to Virtual Camera**, gdy potrzebujesz prywatności.

W razie braku obrazu sprawdź połączenie USB, uprawnienia kamery i inne
programy korzystające z urządzenia. Uruchom IR ponownie. Pomarańczowy
przycisk NUC sygnalizuje zmianę temperatury matrycy o około 1°C, czerwony
około 2°C lub nieudane NUC. To wskaźnik dryfu matrycy. Nie określa błędu
temperatury obiektu.

[Dalsza diagnostyka](README.md#troubleshooting) · [Kompilacja i testy](building.md) · [Architektura](how-it-works.md)
