# WinTunePro 20 Ultimate Edition

Rozpakuj całość do nowego folderu. Uruchom Start-WinTunePro.bat. Przed zmianami zrób kopię. Szczegóły testów w TEST-RESULTS.txt.

## Bezpieczeństwo i cofanie

- U15-RP Punkt przywracania respektuje ochronę i limit Windows.
- U15-UAC Weryfikacja właściciela pulpitu po UAC i odmowa operacji w cudzym profilu.
- U15-DRIFT Porównanie zapisanego stanu z bieżącym przed cofnięciem.
- U15-GAME Identyfikator sesji w zadaniu i ponowna kontrola pod blokadą.
- U15-ULTRA Ultra zmienia tylko szablon i zostawia aktywne instancje usług.
- U15-PART Przerwanie Debloat po błędzie, odrzucenie pominiętych zatwierdzonych akcji profilu.
- U15-CHECK Porównanie usług, planu i eksportu rejestru. Kody 0 bez różnic, 1 zmiany, 2 brak danych.

Testy cofania obejmują syntetyczne eksporty. Stare dzienniki bez stanu końcowego nie pozwalają wykryć każdej późniejszej zmiany. Debloat po błędzie wymaga użycia Przywróć Debloat (od wersji 20 okno proponuje to od razu). Zamkniętych aplikacji i usuniętych pakietów nie zawsze można automatycznie odtworzyć. Eksport rejestru zawiera prywatne dane, trzymaj go lokalnie.

## Zapis dowodów, profile i dostępność

- U16-TX Wspólny zapis stanu przed, celu, odczytu, weryfikacji i błędu dla profili, zasilania, rejestru classic i sesji gry. Parametry pamięci tłumaczeń i liczników. Usunięto 12 lokalnych kopii funkcji językowej.
- U16-PROFILES Węższe zestawy w ośmiu profilach. Comprehensive pomija pakiety Xbox, Gaming zachowuje usługi Xbox, Office Laptop ogranicza zmiany związane z reklamami.
- U16-UI Wyraźniejszy fokus i tekst, nazwy kontrolki dla czytników, F6 i Ctrl + / − / 0.

Test porównuje akcje katalogowe, faktyczne plany zależą od sprzętu i bieżącego stanu. Starsze operacje classic zachowały własny format dziennika; od wersji 20 dostają też wspólny zapis dowodów.

## Smart Optimize 2.0

- U17-LAB Smart Optimize 2.0. Pomiary obciążenia, porównanie klatek z CSV PresentMon, historia akcji i identyfikatory eksperymentów.

Smart Optimize → Zmierz i doradź. Trzy próbki, mediana dostępnych odczytów, brak danych oznaczony kreską. Po wykonaniu profilu porównywane jest po pięć próbek CPU i RAM. Dane FPS pochodzą z dwóch wybranych CSV. Dołącz je do ID wykonanej sesji przyciskiem Porównaj CSV. Próg 5%, kierunek dla czasów klatek jest odwrócony. Niezgodne dane dają wynik nierozstrzygający. To obserwacja, bez dowodu przyczynowości. Sprawdź grę, sterowniki i sprzęt w powtarzalnej próbie.
## Automation 2.0

- U18-RULES Automation 2.0. Reguły planu zasilania dla programów i gier, zasilania sieciowego lub baterii, obciążenia CPU, GPU i RAM oraz dni i godzin. Priorytet, konflikty, histereza, odczekanie, przywracanie, historia i kreator w oknie.

Harmonogram → Automation 2.0. Reguła zmienia tylko aktywny plan zasilania przez transakcje zasilania. Zgoda obowiązuje do zamknięcia okna. Konflikt tego samego priorytetu blokuje zapis. Późniejsza ręczna zmiana planu zatrzymuje automatyzację bez nadpisania. Zamknięcie okna przywraca plan; zmiana po awarii jest widoczna w oknie i w Odzyskiwaniu.

## Extension Manager

- U19-EXT Extension Manager. Deklaratywne rozszerzenia JSON: własne profile optymalizacji i receptury diagnostyczne, import i eksport, paczka z SHA-256, walidacja schematu, zgodność wersji, deklarowane uprawnienia, włączanie, wyłączanie, odinstalowanie, historia i dokumentacja dla twórców.

Historia → Extension Manager. Rozszerzenie nie zawiera kodu i nic nie uruchamia samo. Profil to wbudowany profil bazowy z dodanymi lub wykluczonymi akcjami z katalogu WinTunePro, więc przechodzi przez politykę bezpieczeństwa, podgląd, wybór, YES, dziennik i Odzyskiwanie. Receptura tylko odczytuje dane z zamkniętej listy 9 kontroli. Nowe i zaktualizowane rozszerzenie jest wyłączone do zatwierdzenia uprawnień. Skrót SHA-256 wykrywa uszkodzenie i zmianę pliku, ale nie jest podpisem autora. Format: docs/EXTENSIONS.md, przykład w docs/extensions.

## 20 – etap 1

- U15-PART Po przerwanym Debloat okno od razu proponuje cofnięcie wykonanych kroków (Przywróć Debloat po wpisaniu YES). Odmowa zostawia przycisk Przywróć Debloat.
- U16-TX Dziennik Debloat (usługi, zadania, rejestr, Run, pliki autostartu, Appx) i pozostałe operacje classic (Renowacja, Hardening, reset planów zasilania) zapisują wspólny dowód: stan przed, cel, odczyt i werdykt. Zapis powstaje także po przerwanym przebiegu. Różnica jest zgłaszana, nie poprawiana.
- RC-BUTTONS Test okna przechodzi wszystkie strony i sprawdza, że każdy przycisk ma akcję (obsługę kliknięcia lub polecenie). Wynik etap 1: 258 przycisków, żaden bez akcji (PL i EN).
- Poprawki: tłumaczenie kodu elevated_worker_no_result, nazwy paczek w README i RELEASE, napisy wersji w oknie.

## 20 etap 2

Zgłoszenia z prób etapu 1 (ID RC2-01–RC2-13 w AUDIT-CHANGES.json):

- RC2-01 Ocena konfiguracji jest stała między analizami: chwilowe CPU i wolna pamięć są tylko odczytami.
- RC2-02 Każdy tekst można skopiować (prawy przycisk: Kopiuj zaznaczenie, Kopiuj tekst, Wklej w polach edycji).
- RC2-03 Otwórz lokalizację otwiera folder w Eksploratorze, plik z zaznaczeniem.
- RC2-04 Mniej pracy w tle: odczyty co 2 s na Pulpicie, co 4 s na innych stronach, co 1 s przy nagrywaniu gry; kafelki rysowane po nowym odczycie.
- RC2-05 Debloat mówi, co zrobił: stan dziennika, potwierdzone zmiany w sekcjach i wpisy do sprawdzenia; przycisk Sprawdź dziennik Debloat.
- RC2-06 Ciemny motyw bez białych elementów: style kontrolek, własne okno komunikatu, ciemny pasek tytułu, fokus na bezpiecznej odpowiedzi.
- RC2-07 Minimum CPU: zmiany z katalogu Debloat do wyboru, każda ze skutkiem, nic nie jest zaznaczone z góry.
- RC2-08 Plan zasilania jak w v19: kliknięcie planu od razu go włącza; Przywróć wraca do planu sprzed ostatniej zmiany.
- RC2-09 Przyczyny i Renowacja nie biorą własnego Debloat za obcy debloater; naprawa usług w Renowacji nie omija dziennika Debloat.
- RC2-10 Strona pakietu Pulpit nazywa się Pasek zadań i Start.
- RC2-11 Jedna historia zmian w Odzyskiwaniu z datą, stanem i przyciskiem Przywróć.
- RC2-12 Szybka lista programów z rejestru.
- RC2-13 Listy rozwijane w ciemnym motywie i podpowiedź w pustym Benchmarku.

Poprawki znalezione przy pracy nad etapem 2: polskie znaki w tekstach Renowacji i Prywatności; jeden uszkodzony plik sesji gry nie ukrywa reszty historii; lista sesji klasycznych działa w trybie ścisłym PowerShell, więc sesja z niecofniętą zmianą nie znika z historii (test rc2-classic-sessions-strict); stan wpisów historii nie jest opisywany zdaniem o planie zasilania; kliknięcie planu nie kasuje analizy na Pulpicie; Odzyskiwanie czyta plany na nowo, więc linia o aktywnym planie jest aktualna; średnia CPU działa przy rzadszych odczytach; kafelki na żywo rysują się w trybie ścisłym (stan okna ma klucze tileBeat i tileAt od startu; wykrył to test okna); zdanie po analizie nie mówi już, że pierścień spada za obciążenie; listy poziomu i trwałości Debloat nie stykają się; karta sterownika GPU na Pulpicie nie skacze już między kartą zintegrowaną a NVIDIA/AMD — pokazuje kartę, której wiek sterownika liczy wynik (błąd od etapu 1); test stanu okna obejmuje też ControlsUi.ps1 i RecoveryUi.ps1; App.Actions.ps1 podzielony (limit 800 linii, MIG-11); rejestr: 16 plików bez znacznika przeniesionych z Files do References, nieaktualny test w SC-05, testy w MIG-03 i MIG-07, które zniknęły razem z folderem Components, zastąpione działającymi.

Co sprawdzono, a czego nie, podaje TEST-RESULTS.txt; próby ręczne opisuje TESTING.txt. Paczka nie ma podpisu cyfrowego. Suma SHA-256 ZIP-a, podana w opisie wydania na GitHubie, potwierdza tylko zgodność pliku; wydawcę potwierdza podpis cyfrowy (Authenticode).
