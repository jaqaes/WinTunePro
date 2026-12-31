# Part of v20\classic: Polish letters for the old console texts.
# AUDIT: RC4-08 - many WinTunePro 19 messages were written without Polish letters ("Nie mozna zapisac").
# In the Polish window they get them back at the console boundary (Convert-WtpUiText in UiText.ps1).
# Only whole words from the list change; a word inside a path, a file name or an identifier stays.
# The list comes from the package's own Polish texts: an ASCII word is listed only when the package
# spells it in one way with Polish letters and the ASCII form is not a word of the window texts.

$script:WtpPolishLetterMap = @{}
foreach ($wtpPair in @(
    'adapterow>adapterów', 'az>aż', 'bedzie>będzie', 'bezpieczenstwa>bezpieczeństwa',
    'bezpieczenstwo>bezpieczeństwo', 'biezace>bieżące', 'biezacego>bieżącego', 'blad>błąd', 'bledami>błędami',
    'bledne>błędne', 'bledow>błędów', 'bledu>błędu', 'bledy>błędy', 'brakujace>brakujące',
    'brakujacego>brakującego', 'byc>być', 'bylo>było', 'byly>były', 'calego>całego', 'caly>cały', 'cofnac>cofnąć',
    'cofniecia>cofnięcia', 'cofniecie>cofnięcie', 'cofniete>cofnięte', 'cos>coś', 'czesc>część',
    'czesciowe>częściowe', 'czesciowo>częściowo', 'czesciowy>częściowy', 'czesto>często', 'dluga>długa',
    'dodac>dodać', 'dokladnie>dokładnie', 'dokumentow>dokumentów', 'dolacz>dołącz', 'domyslne>domyślne',
    'domyslnego>domyślnego', 'domyslnie>domyślnie', 'dostep>dostęp', 'dostepna>dostępna', 'dostepne>dostępne',
    'dostepny>dostępny', 'duzo>dużo', 'duzy>duży', 'dziala>działa', 'dzialac>działać', 'dzialaja>działają',
    'dzialania>działania', 'dzialanie>działanie', 'dzwiek>dźwięk', 'efektow>efektów', 'folderow>folderów',
    'glosowy>głosowy', 'glowne>główne', 'glownego>głównego', 'glownie>głównie', 'glowny>główny', 'gosc>gość',
    'gotowosc>gotowość', 'gotowosci>gotowości', 'hasel>haseł', 'inzynierski>inżynierski', 'istnieja>istnieją',
    'istniejace>istniejące', 'istniejacych>istniejących', 'jadra>jądra', 'jesli>jeśli', 'jezeli>jeżeli',
    'jezyk>język', 'juz>już', 'kazde>każde', 'kazdy>każdy', 'kazdym>każdym', 'klikniecie>kliknięcie',
    'kliknieciem>kliknięciem', 'kolidowac>kolidować', 'komponentow>komponentów', 'koncu>końcu', 'krokow>kroków',
    'ktora>która', 'ktore>które', 'ktorego>którego', 'ktorej>której', 'ktory>który', 'ktorych>których',
    'licznikow>liczników', 'liste>listę', 'malo>mało', 'miec>mieć', 'miedzy>między', 'modul>moduł',
    'modulow>modułów', 'modulu>modułu', 'moduly>moduły', 'moga>mogą', 'mogla>mogła', 'mowi>mówi', 'moze>może',
    'mozesz>możesz', 'mozliwe>możliwe', 'mozliwosc>możliwość', 'mozna>można', 'nacisnij>naciśnij',
    'nadpisac>nadpisać', 'nalezy>należy', 'naprawe>naprawę', 'naprawic>naprawić', 'narzedzia>narzędzia',
    'narzedzie>narzędzie', 'nastepnym>następnym', 'niedostepna>niedostępna', 'niedostepny>niedostępny',
    'nieobslugiwane>nieobsługiwane', 'nieprawidlowa>nieprawidłowa', 'nieprawidlowy>nieprawidłowy',
    'nieuzywane>nieużywane', 'niezaleznie>niezależnie', 'niz>niż', 'nizsze>niższe', 'obciazenia>obciążenia',
    'obniza>obniża', 'obowiazuje>obowiązuje', 'oczekujacy>oczekujący', 'odczytac>odczytać', 'odswiez>odśwież',
    'opoznien>opóźnień', 'opoznienia>opóźnienia', 'ostrzezenia>ostrzeżenia', 'ostrzezenie>ostrzeżenie',
    'oszczedny>oszczędny', 'oszczedza>oszczędza', 'oszczedzania>oszczędzania', 'oszczedzanie>oszczędzanie',
    'paczke>paczkę', 'pakietow>pakietów', 'pamiec>pamięć', 'pamieci>pamięci', 'pelna>pełna', 'pelne>pełne',
    'pelnego>pełnego', 'pelny>pełny', 'pewnosc>pewność', 'planow>planów', 'plikow>plików', 'plyty>płyty',
    'podglad>podgląd', 'podgladu>podglądu', 'podlacz>podłącz', 'podswietlenie>podświetlenie', 'pokaze>pokaże',
    'polaczenia>połączenia', 'polaczenie>połączenie', 'pomin>pomiń', 'pominiete>pominięte', 'pominieto>pominięto',
    'pominiety>pominięty', 'ponizej>poniżej', 'ponizsze>poniższe', 'poprawnosc>poprawność', 'porownanie>porównanie',
    'porownuje>porównuje', 'potwierdzic>potwierdzić', 'powloki>powłoki', 'powod>powód', 'powrot>powrót',
    'powstal>powstał', 'powyzej>powyżej', 'pozniej>później', 'pozostaja>pozostają', 'pozostale>pozostałe',
    'proba>próba', 'probki>próbki', 'problemow>problemów', 'probuje>próbuje', 'proby>próby', 'procesow>procesów',
    'prywatnosc>prywatność', 'przeglad>przegląd', 'przegladu>przeglądu', 'przejecia>przejęcia', 'przelacz>przełącz',
    'przelacza>przełącza', 'przelaczanie>przełączanie', 'przelacznik>przełącznik', 'przenoszac>przenosząc',
    'przestac>przestać', 'przestana>przestaną', 'przeszkod>przeszkód', 'przyjal>przyjął', 'przywroc>przywróć',
    'przywrocenia>przywrócenia', 'przywrocenie>przywrócenie', 'przywrocic>przywrócić', 'przywrocisz>przywrócisz',
    'przywrocono>przywrócono', 'przywrocony>przywrócony', 'psuc>psuć', 'pytan>pytań', 'raportow>raportów',
    'reczne>ręczne', 'recznego>ręcznego', 'recznej>ręcznej', 'recznie>ręcznie', 'reczny>ręczny', 'reguly>reguły',
    'rejestrow>rejestrów', 'responsywnosc>responsywność', 'roznica>różnica', 'rozpoczac>rozpocząć',
    'rozpoczeto>rozpoczęto', 'sa>są', 'sciezka>ścieżka', 'sciezke>ścieżkę', 'sciezki>ścieżki', 'sie>się',
    'siec>sieć', 'skladniki>składniki', 'skonczy>skończy', 'sprawdz>sprawdź', 'sprawdzic>sprawdzić',
    'sprobuj>spróbuj', 'sprzet>sprzęt', 'sprzetem>sprzętem', 'sprzetu>sprzętu', 'sredni>średni', 'srednia>średnia',
    'stabilnosc>stabilność', 'stalych>stałych', 'sterownikow>sterowników', 'stracic>stracić', 'swiezy>świeży',
    'szczegoly>szczegóły', 'takze>także', 'testow>testów', 'tez>też', 'tla>tła', 'tlumaczen>tłumaczeń',
    'tresci>treści', 'trybow>trybów', 'udalo>udało', 'uprawnien>uprawnień', 'uruchomic>uruchomić',
    'urzadzen>urządzeń', 'urzadzenia>urządzenia', 'urzadzenie>urządzenie', 'uslug>usług', 'usluga>usługa',
    'uslugach>usługach', 'usluge>usługę', 'uslugi>usługi', 'uspienie>uśpienie', 'ustawien>ustawień', 'usun>usuń',
    'usuniecie>usunięcie', 'usuniete>usunięte', 'usunieto>usunięto', 'utworzyc>utworzyć', 'uzyc>użyć', 'uzyj>użyj',
    'uzytkownicy>użytkownicy', 'uzytkownik>użytkownik', 'uzytkownika>użytkownika', 'uzytkownikow>użytkowników',
    'uzywa>używa', 'uzywane>używane', 'wartosc>wartość', 'watki>wątki', 'wczesniej>wcześniej', 'wczytac>wczytać',
    'wejscia>wejścia', 'wiec>więc', 'wiecej>więcej', 'wiekszosc>większość', 'wlacza>włącza', 'wlaczona>włączona',
    'wlaczone>włączone', 'wlaczony>włączony', 'wlaczyc>włączyć', 'wlasciciela>właściciela', 'wlasciwy>właściwy',
    'wlasnej>własnej', 'wlasny>własny', 'wlasnym>własnym', 'wpisow>wpisów', 'wrocic>wrócić', 'wskaz>wskaż',
    'wspolny>wspólny', 'wybor>wybór', 'wydajnosc>wydajność', 'wydajnosci>wydajności', 'wyglada>wygląda',
    'wyjscie>wyjście', 'wykonac>wykonać', 'wykryc>wykryć', 'wylacz>wyłącz', 'wylacza>wyłącza', 'wylaczen>wyłączeń',
    'wylaczenia>wyłączenia', 'wylaczenie>wyłączenie', 'wylaczona>wyłączona', 'wylaczone>wyłączone',
    'wylaczono>wyłączono', 'wylaczony>wyłączony', 'wylaczyc>wyłączyć', 'wymagac>wymagać', 'wymagaja>wymagają',
    'wyraznie>wyraźnie', 'wznowic>wznowić', 'zabezpieczen>zabezpieczeń', 'zachowac>zachować', 'zadan>zadań',
    'zadnego>żadnego', 'zadziala>zadziała', 'zainstalowac>zainstalować', 'zakonczenie>zakończenie',
    'zakonczona>zakończona', 'zakonczone>zakończone', 'zakonczono>zakończono', 'zakonczony>zakończony',
    'zakonczyc>zakończyć', 'zakonczyl>zakończył', 'zalezne>zależne', 'zamknac>zamknąć', 'zamkniecia>zamknięcia',
    'zamkniecie>zamknięcie', 'zamkniete>zamknięte', 'zamknietych>zamkniętych', 'zapisac>zapisać',
    'zarzadzany>zarządzany', 'zastosowac>zastosować', 'zeby>żeby', 'zepsuc>zepsuć', 'zewnetrzny>zewnętrzny',
    'zglasza>zgłasza', 'zgloszenia>zgłoszenia', 'zmieniaja>zmieniają', 'zmienilo>zmieniło', 'zobaczyc>zobaczyć',
    'zostac>zostać', 'zostaja>zostają', 'zostal>został', 'zostana>zostaną', 'zrob>zrób', 'zrodel>źródeł',
    'zrodla>źródła', 'zrodlem>źródłem', 'zrodlo>źródło', 'zywo>żywo'
)) {
    $wtpSplit = $wtpPair.Split('>')
    $script:WtpPolishLetterMap[$wtpSplit[0]] = $wtpSplit[1]
}
$wtpPolishPattern = '(?<![\p{L}\p{Nd}_\\/.:-])(' + (($script:WtpPolishLetterMap.Keys | Sort-Object Length -Descending) -join '|') + ')(?![\p{L}\p{Nd}_\\/-]|\.[\p{L}\p{Nd}])'
$script:WtpPolishLetterRegex = New-Object System.Text.RegularExpressions.Regex($wtpPolishPattern, 'IgnoreCase, CultureInvariant')

function ConvertTo-WtpPolishLetters {
    param([AllowEmptyString()][string]$Text, $Regex = $script:WtpPolishLetterRegex, $Map = $script:WtpPolishLetterMap)
    if ([string]::IsNullOrEmpty($Text) -or !$Regex -or !$Map) { return $Text }
    $found = $Regex.Matches($Text)
    if (!$found.Count) { return $Text }
    $builder = New-Object System.Text.StringBuilder
    $last = 0
    foreach ($hit in $found) {
        [void]$builder.Append($Text, $last, $hit.Index - $last)
        $word = $hit.Value
        $target = [string]$Map[$word.ToLowerInvariant()]
        if (!$target) { $target = $word }
        elseif ($word.Length -gt 1 -and $word -ceq $word.ToUpperInvariant()) { $target = $target.ToUpperInvariant() }
        elseif ([char]::IsUpper($word[0])) { $target = $target.Substring(0, 1).ToUpperInvariant() + $target.Substring(1) }
        [void]$builder.Append($target)
        $last = $hit.Index + $hit.Length
    }
    [void]$builder.Append($Text, $last, $Text.Length - $last)
    return $builder.ToString()
}