# T2S+ V2 na macOS — analiza kalibracji przed testem sprzętowym

## Co zmieniało odczyt

W aplikacji Swift wartość 76°C była traktowana jako temperatura migawki.
Zapisana wartość zastępowała ją na stałe. Tymczasem temperatura matrycy
zmienia się podczas nagrzewania. Po korekcji pikseli aplikacja dodawała
średnią z zamkniętej migawki, a model odejmował inny poziom zależny od
bieżącego cal00. Różnica tych poziomów trafiała do nieliniowego wzoru.
Dopasowanie jednej temperatury mogło maskować problem do następnego NUC.

W zakresie do 120°C liczymy teraz temperaturę matrycy ze wzoru
`20 − (fpaRaw − 8617) / 37,682` i dodajemy do niej poprawkę użytkownika.
Dla piksela obliczamy `raw − wzorzec + cal00 − 170`. Model odejmuje
ten sam poziom `cal00 − 170`. Dla sygnału równego wzorcowi różnica
wynosi więc zero przed zaokrągleniem i ograniczeniem do 14 bitów.
Na wynik końcowy wpływają też emisyjność, otoczenie i korekta z pamięci kamery.

Podstawą porównania były [model thermaLab](https://github.com/thezenox/thermaLab/blob/d807d8f/lib/t2s/temperature_model.dart),
[sterowanie migawką](https://github.com/thezenox/thermaLab/blob/d807d8f/lib/probe/shutter_control.dart)
i [parametry matrycy](https://github.com/thezenox/thermaLab/blob/d807d8f/lib/t2s/t2s_frame.dart).
Założenie, że migawka ma temperaturę matrycy plus stała poprawka, trzeba
sprawdzić na egzemplarzu V2. W zakresie do 450°C zachowano poprzedni
model i konieczność kalibracji dwupunktowej.

## Co sprawdzić po podłączeniu

1. Wybierz zakres do 120°C. Podczas NUC utrzymuj nieruchomą scenę
   z wyraźnym kontrastem cieplnym. Jednolita ściana może uniemożliwić
   wykrycie ruchu migawki. Wtedy zmień scenę i powtórz NUC przez ⌘R.
2. Ustaw duży matowy cel w odległości około 1 m. Temperaturę powierzchni
   zmierz niezależnie w miejscu celownika. Zapisz temperaturę otoczenia.
   Aplikacja przyjmuje emisyjność 0,95 i 20°C dla powietrza i odbicia.
3. Przed ⌘K zapisz odczyt i plik z Camera → Save Radiometry Snapshot.
   Powtórz po 1, 3, 5 i 10 minutach, za każdym razem mierząc też wzorzec.
   Przy ostrzeżeniu o dryfie zapisz parę plików tuż przed i po ⌘R.
4. Po ustabilizowaniu wykonaj ⌘K na jednym celu. Sprawdź drugi cel
   o podobnej emisyjności i innej temperaturze. Jeśli dopasowujesz dwa
   punkty, zostaw trzeci, pośredni do sprawdzenia wyniku.
5. Uruchom ponownie aplikację. Powtórz pomiar w podobnych warunkach.
   Dla każdego odczytu zanotuj błąd ze znakiem jako wynik aplikacji
   pomniejszony o temperaturę wzorca. Zachowaj też nazwę pliku.

| Obserwacja | Co sprawdzić najpierw |
|---|---|
| Błąd rośnie z czasem | Temperatura FPA przy NUC i podczas pomiaru, zmiana temperatury wzorca |
| Skok po ⌘R na tym samym celu | Czy we wzorcu widać kontury sceny, czy migawka w pełni się zamknęła |
| Błąd zależy od temperatury celu | Emisyjność, odbicia, zakres i skala dopasowania dwupunktowego |
| Małe gorące elementy są za chłodne | Uśrednianie przez optykę i filtr 5×5, porównanie z większym celem |
| Pomiar odrzucony | Odczyt parametrów z metadanych, tryb surowy i wzorzec NUC |

## Granice weryfikacji

Testy syntetyczne silnika Standard sprawdzają układ danych, korekcję pikseli, obrót,
model temperatury i zgodność odtworzenia z Pythonem. Oba programy
korzystają z tej samej rodziny wzorów. Błąd wspólny dla obu może pozostać
niewidoczny. Nie znamy jeszcze błędu w °C wobec wzorca, powtarzalności
migawki ani opóźnienia po zmianie zakresu na tym egzemplarzu.
Poprawki są zapisywane osobno dla zakresów, ale nie dla numerów seryjnych.
Przy zmianie kamery należy zresetować kalibrację.

## Ocena silnika Empirical w kompilacji 75

**Standard pozostaje domyślnym wyborem.** Empirical ma sens w krótkiej
serii pomiarów tego samego materiału, przy stałej odległości i otoczeniu.
Przy badaniu jednocześnie matowej ściany, szkła i metalu jedna krzywa może
przypisać tę samą temperaturę obiektom o tej samej wartości sygnału mimo
różnych temperatur rzeczywistych. Weryfikacja środka obrazu nie określa
też błędu przy jego krawędziach. Brakuje danych, żeby któremukolwiek
silnikowi przypisać przewagę dokładności na tym egzemplarzu.

### Co wykazały próby

| Próba | Wynik i konsekwencja |
|---|---|
| 1 piksel z 49 152 poza profilem | Kompilacja 74 odrzucała cały obraz. Teraz pozostaje 49 151 użytecznych odczytów. Aplikacja pomija globalne minimum i maksimum, żeby nie ukryć poza skalą np. najgorętszego miejsca. |
| Nasycenie pojedynczego piksela w środku obrazu | Odrzucone zostaje 25 wyników zależnych od niego przez filtr 5 × 5. Test obejmuje cztery obroty. |
| Zmiana celu w chwili zatwierdzenia lub skok temperatury matrycy w trakcie próbkowania | Stara mediana mogła ukryć zmianę. Teraz ostatni sygnał i cały zakres temperatur matrycy podlegają osobnej kontroli. |
| 601 temperatur od 0 do 60°C, sztuczny sygnał s = 10T + 0,04T² − 250 | Dla dopasowania w 0, 30, 60°C i kontroli w 15 i 45°C największy błąd interpolacji wyniósł 0,524°C. |
| Dodatkowe 40 jednostek sygnału przy celu 30°C i niezmienionej temperaturze matrycy | Odczyt wzrósł o 3,173°C. Sam limit dryfu matrycy nie wykrywa takiego przesunięcia. Wartość 40 jest testowym zaburzeniem, bez oszacowania częstości występowania w kamerze. |

Próby można powtórzyć skryptami `camera_extension/Tests/run.sh` i
`camera_extension/Tests/workspace.sh`. Wszystkie powyższe przypadki są
syntetyczne. Błąd interpolacji na zadanej funkcji nic nie mówi o błędzie
kamery wobec wzorca fizycznego.

### Jak sprawdzić oba silniki na kamerze

1. Po rozgrzaniu i NUC przygotuj trzy duże matowe powierzchnie lub jeden
   stabilizowany cel w trzech temperaturach. Przykładowe punkty to 10, 25
   i 40°C. Wprowadź rzeczywiste wskazania niezależnego termometru.
2. Zbuduj profil przez **Camera → Temperature Engine → Build Five-Point
   Profile…**. Po trzech temperaturach zmierz dodatkowo dwa poziomy,
   na przykład około 17 i 33°C. Te dwa punkty służą do przyjęcia profilu.
   Zapisuj także próby odrzucone. Dobieranie wpisywanych temperatur do
   oczekiwanego wyniku unieważnia kontrolę.
3. Do właściwego porównania odłóż inne temperatury, np. 14, 22 i 36°C.
   Na każdym poziomie zmierz temperaturę powierzchni przed serią i po niej.
   Przełączaj Standard i Empirical w ramach tego samego NUC. Zapisz po kilka
   odczytów z tego samego obszaru, ze środka i z brzegu kadru. Zanotuj czas,
   zakres, odległość, materiał, temperaturę matrycy, odrzucone odczyty
   i niepewność termometru odniesienia.
4. Powtórz po 5 i 10 minutach. **Verify Current Profile…** porównuje
   środkowy obszar z nowym pomiarem bez zmiany krzywej. Błąd przekraczający
   2°C usuwa profil i przywraca Standard. Brak wyniku oznacza brak oceny.
   Po NUC lub zmianie zakresu zbuduj osobny profil.
5. Dla każdego silnika osobno policz średni błąd ze znakiem, średni błąd
   bezwzględny, największy błąd bezwzględny i odsetek odrzuceń. Porównaj te
   same cele. Nie traktuj wielu kolejnych klatek tego samego celu jako
   niezależnych wzorców.

### Założenia robocze

Silnik odejmuje od pikseli uśredniony obraz zamkniętej migawki. Usuwa
znane martwe piksele, wygładza sygnał i oblicza krzywą Hermite’a bez
zaokrąglania sygnału do liczb całkowitych. Dla każdego wzorca zbiera
15 median z obszaru 9 × 9. Dopuszczalna rozpiętość środkowych 80% pikseli
wynosi 16 jednostek, a 13 środkowych median z 15 klatek najwyżej 8.
Ostatnia mediana może odbiegać od mediany serii najwyżej o 8 jednostek.
Rozrzut przeliczony orientacyjnie nachyleniem odcinka nie może przekroczyć
2°C. To progi eksperymentalne. Mogą wymagać osobnego dostrojenia dla obu
zakresów na podstawie rzeczywistych zapisów.

Ograniczenie zmian temperatury matrycy do 1°C obejmuje NUC, próbki
kalibracyjne i obecne wskazanie matrycy. Nie kompensuje zmian promieniowania
odbitego, odległości, materiału ani dryfu przy niezmienionym wskazaniu.
Dwa udane sprawdzenia w granicach 2°C nie gwarantują takiego błędu na
całej krzywej.
