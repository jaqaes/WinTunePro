# Part of v20\classic: console texts, input and the PL/EN text helpers.
# v19 functions the WinTunePro 20 classic operations run (loaded by Classic.ps1), from the
# WinTunePro 19 file scripts\core.ps1 (MIG-09 changes are marked AUDIT; regrouped by responsibility in beta 13).

function UI {
    param([Parameter(Mandatory)][string]$Pl, [Parameter(Mandatory)][string]$En)
    if ($script:UILang -eq 'pl') { return $Pl }
    return $En
}

function Convert-WtpUiText {
    param([AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return $Text }

    # Safety-only UI translator for legacy/hardcoded console strings.
    # Stage22 hardening: map entries are objects, not nested arrays. This prevents
    # PowerShell array flattening from turning a pair into a scalar string and
    # crashing on `.Count`.
    $result = [string]$Text
    $map = @()

    if ($script:UILang -eq 'en') {
        $map = @(
            [pscustomobject]@{ Source = 'Zasilanie: High Performance + polityka CPU (AC)'; Target = 'Power: High Performance + CPU policy (AC)' }
            [pscustomobject]@{ Source = 'Interfejs: wylaczenie animacji i efektow wizualnych'; Target = 'Interface: disable animations and visual effects' }
            [pscustomobject]@{ Source = 'Gaming: Game Mode, DVR off, priorytet procesora'; Target = 'Gaming: Game Mode, DVR off, CPU priority' }
            [pscustomobject]@{ Source = 'GPU: shader cache, TDR, tweaki sterownika'; Target = 'GPU: shader cache, TDR, driver tweaks' }
            [pscustomobject]@{ Source = 'Timer: globalny timer systemowy 0.5ms (GlobalTimerResolutionRequests)'; Target = 'Timer: global 0.5ms system timer request (GlobalTimerResolutionRequests)' }
            [pscustomobject]@{ Source = 'Siec: wylaczenie oszczedzania energii adapterow'; Target = 'Network: disable adapter power saving' }
            [pscustomobject]@{ Source = 'Siec: flush DNS cache'; Target = 'Network: flush DNS cache' }
            [pscustomobject]@{ Source = 'Uslugi: optymalizacja uslug w tle'; Target = 'Services: background service tuning' }
            [pscustomobject]@{ Source = 'Czyszczenie: foldery tymczasowe'; Target = 'Cleanup: temporary folders' }
            [pscustomobject]@{ Source = 'Gaming Session: przeglad i zamkniecie ciezkich aplikacji w tle'; Target = 'Gaming Session: review and close heavy background applications' }
            [pscustomobject]@{ Source = 'wymaga -EnableExperimentalTweaks'; Target = 'requires -EnableExperimentalTweaks' }
            [pscustomobject]@{ Source = 'tylko desktop'; Target = 'desktop only' }
            [pscustomobject]@{ Source = 'wymaga zasilania AC'; Target = 'requires AC power' }
            [pscustomobject]@{ Source = 'wymaga dedykowanego GPU'; Target = 'requires a dedicated GPU' }
            [pscustomobject]@{ Source = 'system w domenie'; Target = 'domain-joined system' }
            [pscustomobject]@{ Source = 'system zarzadzany przez MDM/Intune'; Target = 'MDM/Intune-managed system' }
            [pscustomobject]@{ Source = 'Hyper-V wlaczony'; Target = 'Hyper-V enabled' }
            [pscustomobject]@{ Source = 'BitLocker aktywny'; Target = 'BitLocker enabled' }
            [pscustomobject]@{ Source = 'brak dedykowanego GPU - MSI mode nie ma sensu'; Target = 'no dedicated GPU - MSI mode is not applicable' }
            [pscustomobject]@{ Source = 'brak typowych overlayi - MPO disable pomijam'; Target = 'no typical overlays - skipping MPO disable' }
            [pscustomobject]@{ Source = 'v18 nie uruchamia automatycznie szerokich napraw Store, sieci, DISM/SFC ani resetu zasilania. Te przepisy sa manual-only do czasu dalszego hardeningu.'; Target = 'v18 does not run broad Store, network, DISM/SFC or power reset repairs automatically. Those recipes are manual-only until later hardening.' }
            [pscustomobject]@{ Source = 'Uczciwy szacunek: zwykle 0-3% FPS lub mniej; 3-10% glownie wtedy, gdy wylaczenie VBS/HVCI pomaga konkretnej grze.'; Target = 'Honest estimate: usually 0-3% FPS or less; 3-10% mainly happens when disabling VBS/HVCI helps a specific game.' }
            [pscustomobject]@{ Source = 'Nie ma jeszcze werdyktu po optymalizacji. Uruchom Optimize/Guarded Apply, potem Analyze pokaze tu wynik przed/po.'; Target = 'No post-optimize verdict yet. Run Optimize/Guarded Apply, then Analyze will show the before/after result here.' }
            [pscustomobject]@{ Source = 'Ten tryb jest tylko do odczytu. Operacje destrukcyjne Appx i Extreme Lab wymagają jawnego trybu Advanced.'; Target = 'This command is read-only. Destructive Appx and Extreme Lab operations require explicit Advanced mode.' }
            [pscustomobject]@{ Source = 'Tryb podgladu jest tylko do odczytu. Wygenerowano Recommended Fix, ale nie zastosowano optymalizacji.'; Target = 'Preview mode is read-only. Recommended Fix was generated but no optimizations were applied.' }
            [pscustomobject]@{ Source = 'Pokazuje tylko opcje, ktore ten profil faktycznie moze ruszac. Maximum pozostaje celowo agresywny.'; Target = 'Only options that this profile can actually touch are shown. Maximum remains explicitly aggressive.' }
            [pscustomobject]@{ Source = 'Preview tylko: najpierw wygeneruj plan. Uruchom ponownie z -Execute, aby zastosowac wybrane akcje.'; Target = 'Preview only: generate plan first. Re-run with -Execute to apply selected actions.' }
            [pscustomobject]@{ Source = 'Jeden pakiet: telemetria/WU/uslugi/siec/VBS. Zwykle 0-3%, czasem 3-10% gdy VBS blokowal wydajnosc'; Target = 'One package: telemetry/WU/services/network/VBS. Usually 0-3%, sometimes 3-10% when VBS was limiting performance' }
            [pscustomobject]@{ Source = 'Performance Feel Mode zostaje osobno, bo to bezpieczny modul, nie czesc pakietu ryzyka.'; Target = 'Performance Feel Mode stays separate because it is a safe module, not part of the risky pack.' }
            [pscustomobject]@{ Source = 'Opinia inzynierska: uzywaj jako swiadomego eksperymentu, nie jako domyslnego presetu.'; Target = 'Engineering opinion: use it as a deliberate experiment, not as a default preset.' }
            [pscustomobject]@{ Source = 'Kreator profilu zakonczony. Sprawdz JSON przed skopiowaniem do data\v18\profiles.'; Target = 'Profile Builder completed. Review JSON before copying into data\v18\profiles.' }
            [pscustomobject]@{ Source = 'Uruchom jako admin przed gra. Zamyka tylko wybrane aplikacje po potwierdzeniu.'; Target = 'Run as admin before gaming. Closes only selected apps after confirmation.' }
            [pscustomobject]@{ Source = 'Podglad Recommended Fix jest tylko do odczytu. Nie zastosowano optymalizacji.'; Target = 'Recommended Fix preview is read-only. No optimizations were applied.' }
            [pscustomobject]@{ Source = 'Ten tryb jest tylko do odczytu. Nie naprawia ani nie zmienia Windows Update.'; Target = 'This command is read-only. It does not repair or change Windows Update.' }
            [pscustomobject]@{ Source = 'Smart Analysis jest tylko do odczytu. Sprawdz wygenerowany plan przed Apply.'; Target = 'Smart Analysis is read-only. Review the generated plan before Apply.' }
            [pscustomobject]@{ Source = 'Przepis [all/windows-update/store/network/power/system-image]'; Target = 'Recipe [all/windows-update/store/network/power/system-image]' }
            [pscustomobject]@{ Source = 'Pakiet diagnostyczny v18 utworzony lokalnie. Sprawdz przed udostepnieniem.'; Target = 'Issue bundle v18 created locally. Review before sharing.' }
            [pscustomobject]@{ Source = 'Pakiet diagnostyczny 2.0 utworzony lokalnie. Sprawdz przed udostepnieniem.'; Target = 'Issue Bundle 2.0 created locally. Review before sharing.' }
            [pscustomobject]@{ Source = 'Przeglad ciezkich aplikacji i proba lagodnego zamkniecia przed Force'; Target = 'Review heavy apps and try graceful close before force' }
            [pscustomobject]@{ Source = 'Uruchom ponownie z -SessionId <id> -Create, aby wygenerowac paczke.'; Target = 'Re-run with -SessionId <id> -Create to generate a bundle.' }
            [pscustomobject]@{ Source = 'Gaming Session Helper - procesy w tle do ewentualnego zamkniecia'; Target = 'Gaming Session Helper - background processes that can be closed' }
            [pscustomobject]@{ Source = 'Podglad planu extreme/comprehensive WinTunePro v18 zakonczony.'; Target = 'WinTunePro extreme/comprehensive plan preview completed.' }
            [pscustomobject]@{ Source = 'nacisnij Enter aby pominac, D aby zobaczyc pelna dokumentacje'; Target = 'press Enter to skip, D to view full documentation' }
            [pscustomobject]@{ Source = 'Jeden wybor TAK/NIE dla zestawu bardziej agresywnych zmian.'; Target = 'One YES/NO choice for a set of more aggressive changes.' }
            [pscustomobject]@{ Source = 'Podglad Centrum Naprawy preview WinTunePro v18 zakonczony.'; Target = 'WinTunePro Repair Center plan preview completed.' }
            [pscustomobject]@{ Source = 'Ten tryb jest tylko do odczytu. Nie stosuje optymalizacji.'; Target = 'Mode plan is read-only. It does not apply optimizations.' }
            [pscustomobject]@{ Source = 'Ochrona Windows Update preview WinTunePro v18 zakonczona.'; Target = 'WinTunePro Windows Update Guard completed.' }
            [pscustomobject]@{ Source = 'laptop - pomijam agresywny tuning sterownikow sieciowych'; Target = 'laptop - skipping aggressive network driver tuning' }
            [pscustomobject]@{ Source = 'Apply Centrum Naprawy preview WinTunePro v18 zakonczony.'; Target = 'WinTunePro Repair Center apply completed.' }
            [pscustomobject]@{ Source = 'Gotowe. Po grze odpal aplikacje normalnie z menu Start.'; Target = 'Done. After gaming, start apps normally from the Start menu.' }
            [pscustomobject]@{ Source = 'Benchmark / bazowy pomiar opoznien zakonczony. Probki:'; Target = 'Benchmark / Latency baseline completed. Samples:' }
            [pscustomobject]@{ Source = 'brak dodatkowych nieodwracalnych zmian w default flow'; Target = 'no additional irreversible changes in the default flow' }
            [pscustomobject]@{ Source = 'Podglad zalecanej naprawy WinTunePro v18 zakonczony.'; Target = 'WinTunePro Recommended Fix preview completed.' }
            [pscustomobject]@{ Source = 'Kontrolowane zastosowanie WinTunePro v18 zakonczone.'; Target = 'WinTunePro guarded apply completed.' }
            [pscustomobject]@{ Source = 'Ochrona Windows Update v18 zakonczona. Tylko odczyt.'; Target = 'Windows Update Guard v18 completed. Read-only.' }
            [pscustomobject]@{ Source = 'Kontrola zaufania i zasad WinTunePro v18 zakonczona.'; Target = 'WinTunePro Trust & Policy Check completed.' }
            [pscustomobject]@{ Source = 'Sprawdz to archiwum przed publicznym udostepnieniem.'; Target = 'Review this archive before sharing it publicly.' }
            [pscustomobject]@{ Source = 'Zaawansowane: porownanie benchmarkow miedzy sesjami'; Target = 'Advanced: Cross-session benchmark comparison' }
            [pscustomobject]@{ Source = 'Plan Centrum reinstalacji Appx utworzony. Pozycje:'; Target = 'Appx Reinstall Center plan created. Items:' }
            [pscustomobject]@{ Source = 'Plan sesji wydajnosci utworzony. Najpierw podglad.'; Target = 'Performance Session plan created. Preview-first.' }
            [pscustomobject]@{ Source = 'Podglad Recommended Fix WinTunePro v18 zakonczony.'; Target = 'WinTunePro Recommended Fix preview completed.' }
            [pscustomobject]@{ Source = '--- Swiadome opcje ryzykowne dla tego profilu ---'; Target = '--- Conscious risky options for this profile ---' }
            [pscustomobject]@{ Source = 'Pakiet Ryzyka wlaczony jako jeden modul zbiorczy.'; Target = 'Risk Pack enabled as one combined module.' }
            [pscustomobject]@{ Source = 'Pomiar pressure przez Get-Counter przez 8 sekund'; Target = 'Measuring pressure with Get-Counter for 8 seconds' }
            [pscustomobject]@{ Source = '--- OPCJONALNY MODUL ZBIORCZY: PAKIET RYZYKA ---'; Target = '--- OPTIONAL COMBINED MODULE: RISK PACK ---' }
            [pscustomobject]@{ Source = 'Zaawansowane: bazowa kontrola bezpieczenstwa CIS'; Target = 'Advanced: CIS Security Baseline' }
            [pscustomobject]@{ Source = 'High Performance, Fast Startup off, polityka CPU'; Target = 'High Performance, Fast Startup off, CPU policy' }
            [pscustomobject]@{ Source = 'Inteligentna analiza WinTunePro v18 zakonczona.'; Target = 'WinTunePro Smart Analysis completed.' }
            [pscustomobject]@{ Source = 'laptop - VBS/HVCI zostawiam dla bezpieczenstwa'; Target = 'laptop - keeping VBS/HVCI for safety' }
            [pscustomobject]@{ Source = 'Animacje off, efekty wizualne min, Widgets off'; Target = 'Animations off, visual effects minimized, Widgets off' }
            [pscustomobject]@{ Source = 'Wlaczyc Performance Feel Mode dla tego profilu'; Target = 'Enable Performance Feel Mode for this profile' }
            [pscustomobject]@{ Source = 'Podglad planu trybu WinTunePro v18 zakonczony.'; Target = 'WinTunePro mode plan completed.' }
            [pscustomobject]@{ Source = 'Kontrola wydania WinTunePro v18 zakończona.'; Target = 'WinTunePro release check completed.' }
            [pscustomobject]@{ Source = 'Brak typowych ciezkich procesow do zamkniecia.'; Target = 'No typical heavy processes to close.' }
            [pscustomobject]@{ Source = 'Pakiet diagnostyczny WinTunePro v18 utworzony.'; Target = 'WinTunePro issue bundle created.' }
            [pscustomobject]@{ Source = 'Wlaczyc caly Pakiet Ryzyka dla tego profilu?'; Target = 'Enable the whole Risk Pack for this profile?' }
            [pscustomobject]@{ Source = 'Zastosowanie Centrum Naprawy v18 zakonczone.'; Target = 'Repair Center v18 apply completed.' }
            [pscustomobject]@{ Source = 'Silnik inteligentnej analizy v18 zakonczony.'; Target = 'Smart Analysis Engine v18 completed.' }
            [pscustomobject]@{ Source = 'Nieprawidlowa odpowiedz. Wpisz T/N albo Y/N.'; Target = 'Invalid answer. Enter T/N or Y/N.' }
            [pscustomobject]@{ Source = 'Plan zaawansowanego odzyskiwania utworzony.'; Target = 'Advanced Recovery plan created.' }
            [pscustomobject]@{ Source = '==> Pomiar systemu PRZED optymalizacja...'; Target = '==> Measuring system BEFORE optimization...' }
            [pscustomobject]@{ Source = 'Znaleziono wynik ostatniej optymalizacji:'; Target = 'Last optimization result found:' }
            [pscustomobject]@{ Source = 'pelna warstwa zaawansowanego raportu'; Target = 'advanced report implementation layer' }
            [pscustomobject]@{ Source = 'brak NVIDIA/AMD GPU cache do czyszczenia'; Target = 'no NVIDIA/AMD GPU cache to clean' }
            [pscustomobject]@{ Source = 'Podglad apply WinTunePro v18 zakonczony.'; Target = 'WinTunePro apply completed.' }
            [pscustomobject]@{ Source = 'Podglad Centrum Naprawy v18 zakonczony.'; Target = 'Repair Center v18 preview completed.' }
            [pscustomobject]@{ Source = 'Selektywne zastosowanie v18 zakonczone.'; Target = 'Selective Apply v18 completed.' }
            [pscustomobject]@{ Source = '==> Pomiar systemu PO optymalizacji...'; Target = '==> Measuring system AFTER optimization...' }
            [pscustomobject]@{ Source = 'katalog 66 pozycji + bezpieczny raport'; Target = '66-item catalog + safe report' }
            [pscustomobject]@{ Source = 'Tryb wyjasnien wygenerowany. Pozycje:'; Target = 'Explain Mode generated. Items:' }
            [pscustomobject]@{ Source = 'punkt przywracania systemu utworzony'; Target = 'system restore point created' }
            [pscustomobject]@{ Source = 'pelny raport niezaleznie od profilu'; Target = 'full report regardless of profile' }
            [pscustomobject]@{ Source = 'WYMAGANY dla pelnego efektu tweakow'; Target = 'REQUIRED for full tweak effect' }
            [pscustomobject]@{ Source = 'Zamknac te procesy przed gra? [t/N]'; Target = 'Close these processes before gaming? [y/N]' }
            [pscustomobject]@{ Source = 'system zarzadzany przez MDM/Intune'; Target = 'MDM/Intune-managed system' }
            [pscustomobject]@{ Source = 'Oszczedzanie energii adapterow off'; Target = 'Adapter power saving off' }
            [pscustomobject]@{ Source = 'Performance Feel Mode (bezpieczny)'; Target = 'Performance Feel Mode (safe)' }
            [pscustomobject]@{ Source = 'Zaawansowane: NUMA / topologia CPU'; Target = 'Advanced: NUMA / CPU Topology' }
            [pscustomobject]@{ Source = 'Podglad WinTunePro v18 zakonczony.'; Target = 'WinTunePro plan preview completed.' }
            [pscustomobject]@{ Source = 'Walidacja po restarcie zaplanowana'; Target = 'Post-restart validation scheduled' }
            [pscustomobject]@{ Source = 'Zaawansowane: pomiar latencji DPC'; Target = 'Advanced: DPC Latency measurement' }
            [pscustomobject]@{ Source = 'mozesz wylaczyc ponizsze pozycje'; Target = 'you can disable the items below' }
            [pscustomobject]@{ Source = 'MPO wylaczony (mniej stutterow)'; Target = 'MPO disabled (less stutter)' }
            [pscustomobject]@{ Source = 'Efekty wizualne zminimalizowane'; Target = 'Visual effects minimized' }
            [pscustomobject]@{ Source = 'TEMP i Windows\Temp czyszczenie'; Target = 'TEMP and Windows\Temp cleanup' }
            [pscustomobject]@{ Source = 'Brak wyraznych zrodel stutterow'; Target = 'No clear stutter sources' }
            [pscustomobject]@{ Source = 'Nacisnij Enter aby kontynuowac'; Target = 'Press Enter to continue' }
            [pscustomobject]@{ Source = 'Plan High/Ultimate Performance'; Target = 'High/Ultimate Performance plan' }
            [pscustomobject]@{ Source = 'Cache shader GPU wyczyszczony'; Target = 'GPU shader cache cleaned' }
            [pscustomobject]@{ Source = 'Co moze zepsuc lub pogorszyc:'; Target = 'What it can break or worsen:' }
            [pscustomobject]@{ Source = 'Kontrola wydania v18 zakończona.'; Target = 'v18 release check completed.' }
            [pscustomobject]@{ Source = 'Animacje taskbar wylaczone'; Target = 'Taskbar animations disabled' }
            [pscustomobject]@{ Source = 'Raporty: roznica snapshot'; Target = 'Reports: snapshot diff' }
            [pscustomobject]@{ Source = 'Tworzenie raportu analizy'; Target = 'Creating analysis report' }
            [pscustomobject]@{ Source = 'Wymagany restart po sesji'; Target = 'Restart required after session' }
            [pscustomobject]@{ Source = 'Pliki tymczasowe usuniete'; Target = 'Temporary files removed' }
            [pscustomobject]@{ Source = 'Plan trybu v18 utworzony:'; Target = 'Mode plan v18 completed:' }
            [pscustomobject]@{ Source = 'Nie znaleziono sesji v18.'; Target = 'No v18 sessions found.' }
            [pscustomobject]@{ Source = 'Zaawansowana diagnostyka'; Target = 'Advanced diagnostics' }
            [pscustomobject]@{ Source = 'pelny obraz po restarcie'; Target = 'full picture after restart' }
            [pscustomobject]@{ Source = 'Rollback v18 zakonczony.'; Target = 'Rollback v18 completed.' }
            [pscustomobject]@{ Source = 'Utwardzanie zabezpieczen'; Target = 'Hardening' }
            [pscustomobject]@{ Source = 'wymaga dedykowanego GPU'; Target = 'requires dedicated GPU' }
            [pscustomobject]@{ Source = 'Nieodwracalne czesciowo'; Target = 'Partially irreversible' }
            [pscustomobject]@{ Source = 'DOKUMENTACJA TECHNICZNA'; Target = 'TECHNICAL DOCUMENTATION' }
            [pscustomobject]@{ Source = 'brak plikow / pominiete'; Target = 'no files / skipped' }
            [pscustomobject]@{ Source = 'Autostart do przegladu'; Target = 'Startup items for review' }
            [pscustomobject]@{ Source = 'brak typowych overlayi'; Target = 'no typical overlays' }
            [pscustomobject]@{ Source = 'Fast Startup wylaczony'; Target = 'Fast Startup disabled' }
            [pscustomobject]@{ Source = 'Priorytet CPU dla gier'; Target = 'CPU priority for games' }
            [pscustomobject]@{ Source = 'Cache DNS wyczyszczony'; Target = 'DNS cache flushed' }
            [pscustomobject]@{ Source = 'Dlaczego nie Maximum :'; Target = 'Why not Maximum :' }
            [pscustomobject]@{ Source = 'Brak mierzalnej zmiany'; Target = 'NoMeasurableChange' }
            [pscustomobject]@{ Source = 'NOWE / Co nowego w v18'; Target = 'NEW / What changed in v18' }
            [pscustomobject]@{ Source = 'Autotest / Diagnostyka'; Target = 'Self-Test / Diagnostics' }
            [pscustomobject]@{ Source = 'Ustawienia / Interfejs'; Target = 'Settings / Interface' }
            [pscustomobject]@{ Source = 'brak dedykowanego GPU'; Target = 'no dedicated GPU' }
            [pscustomobject]@{ Source = 'CZYSZCZENIE / NAPRAWA'; Target = 'CLEANUP / REPAIR' }
            [pscustomobject]@{ Source = 'Nieobslugiwane apply:'; Target = 'UnsupportedApply:' }
            [pscustomobject]@{ Source = 'Nadal ogranicza wynik'; Target = 'Still limiting score' }
            [pscustomobject]@{ Source = 'pomijam na laptopie'; Target = 'skipping on laptop' }
            [pscustomobject]@{ Source = 'Profil sugerowany :'; Target = 'Suggested profile :' }
            [pscustomobject]@{ Source = 'Gotowosc rollbacku:'; Target = 'Rollback readiness:' }
            [pscustomobject]@{ Source = 'Dostepne sesje v18:'; Target = 'Available v18 sessions:' }
            [pscustomobject]@{ Source = 'PODSUMOWANIE SESJI'; Target = 'SESSION SUMMARY' }
            [pscustomobject]@{ Source = 'Game Mode wlaczony'; Target = 'Game Mode enabled' }
            [pscustomobject]@{ Source = 'Game DVR wylaczony'; Target = 'Game DVR disabled' }
            [pscustomobject]@{ Source = 'Kandydaci profilu:'; Target = 'Profile candidates:' }
            [pscustomobject]@{ Source = 'Kandydaci profili:'; Target = 'Candidate profiles:' }
            [pscustomobject]@{ Source = 'Karta specyfikacji'; Target = 'Spec Sheet' }
            [pscustomobject]@{ Source = 'prawidlowy poziom'; Target = 'normal level' }
            [pscustomobject]@{ Source = 'Widgets wylaczone'; Target = 'Widgets disabled' }
            [pscustomobject]@{ Source = 'Konflikty zasad :'; Target = 'Policy conflicts :' }
            [pscustomobject]@{ Source = 'Restart wymagany'; Target = 'Restart required' }
            [pscustomobject]@{ Source = 'Hyper-V wlaczony'; Target = 'Hyper-V enabled' }
            [pscustomobject]@{ Source = 'byly uruchomione'; Target = 'were running' }
            [pscustomobject]@{ Source = 'XMP/EXPO aktywne'; Target = 'XMP/EXPO active' }
            [pscustomobject]@{ Source = 'Gotowe! Raporty:'; Target = 'Done! Reports:' }
            [pscustomobject]@{ Source = 'Wykryte cechy  :'; Target = 'Detected traits  :' }
            [pscustomobject]@{ Source = 'Asystent glosowy'; Target = 'Voice Assistant' }
            [pscustomobject]@{ Source = 'Eksperymentalne'; Target = 'Experimental' }
            [pscustomobject]@{ Source = 'sprawdzen zdalo'; Target = 'checks passed' }
            [pscustomobject]@{ Source = 'kluczowe tweaki'; Target = 'key tweaks' }
            [pscustomobject]@{ Source = 'uruchom Analyze'; Target = 'run Analyze' }
            [pscustomobject]@{ Source = 'Timer systemowy'; Target = 'System timer' }
            [pscustomobject]@{ Source = 'Zoptymalizowano'; Target = 'Optimized' }
            [pscustomobject]@{ Source = 'PAMIEC / SPRZET'; Target = 'MEMORY / HARDWARE' }
            [pscustomobject]@{ Source = 'Uslugi'; Target = 'Services' }
            [pscustomobject]@{ Source = 'Niepowodzenia :'; Target = 'Failed :' }
            [pscustomobject]@{ Source = 'Wymaga restartu'; Target = 'Needs restart' }
            [pscustomobject]@{ Source = 'Eksperymentalny'; Target = 'Experimental' }
            [pscustomobject]@{ Source = 'nie wykonywano'; Target = 'not executed' }
            [pscustomobject]@{ Source = 'Naprawa'; Target = 'Repair' }
            [pscustomobject]@{ Source = 'tylko desktop'; Target = 'desktop only' }
            [pscustomobject]@{ Source = 'Sterownik GPU'; Target = 'GPU driver' }
            [pscustomobject]@{ Source = 'WYNIK SYSTEMU'; Target = 'SYSTEM SCORE' }
            [pscustomobject]@{ Source = 'Ograniczenia:'; Target = 'Bottlenecks:' }
            [pscustomobject]@{ Source = 'Rekomendacja:'; Target = 'Recommend:' }
            [pscustomobject]@{ Source = 'Wymaga zgody:'; Target = 'ConsentRequired:' }
            [pscustomobject]@{ Source = 'Wynik systemu'; Target = 'System Performance Verdict' }
            [pscustomobject]@{ Source = 'Start systemu'; Target = 'Boot' }
            [pscustomobject]@{ Source = 'Pakiet Ryzyka'; Target = 'Risk Pack' }
            [pscustomobject]@{ Source = 'Pakiet ryzyka'; Target = 'Risk Pack' }
            [pscustomobject]@{ Source = 'Czyszczenie:'; Target = 'Cleanup:' }
            [pscustomobject]@{ Source = 'Interfejs UI'; Target = 'UI interface' }
            [pscustomobject]@{ Source = 'Siec'; Target = 'Network' }
            [pscustomobject]@{ Source = 'Raport HTML:'; Target = 'HTML report:' }
            [pscustomobject]@{ Source = 'Po zmianach:'; Target = 'After   :' }
            [pscustomobject]@{ Source = 'Ostrzezenia:'; Target = 'Warnings:' }
            [pscustomobject]@{ Source = 'Niezalecane:'; Target = 'Not recommended:' }
            [pscustomobject]@{ Source = 'Zablokowane:'; Target = 'Blocked:' }
            [pscustomobject]@{ Source = 'Ostrzezenia'; Target = 'Warnings' }
            [pscustomobject]@{ Source = 'ZAKTUALIZUJ'; Target = 'UPDATE' }
            [pscustomobject]@{ Source = 'Czyszczenie'; Target = 'Cleanup' }
            [pscustomobject]@{ Source = 'Opcjonalne:'; Target = 'Optional:' }
            [pscustomobject]@{ Source = 'Zasilanie:'; Target = 'Power:' }
            [pscustomobject]@{ Source = 'Interfejs:'; Target = 'Interface:' }
            [pscustomobject]@{ Source = 'Walidacja:'; Target = 'Validation:' }
            [pscustomobject]@{ Source = 'zakonczona'; Target = 'completed' }
            [pscustomobject]@{ Source = 'Wylaczono:'; Target = 'Disabled:' }
            [pscustomobject]@{ Source = 'stabilnosc'; Target = 'stability' }
            [pscustomobject]@{ Source = 'Zatrzymano'; Target = 'Stopped' }
            [pscustomobject]@{ Source = 'Bezpieczny'; Target = 'Safe' }
            [pscustomobject]@{ Source = 'Co wlacza:'; Target = 'What it enables:' }
            [pscustomobject]@{ Source = 'Dziennik :'; Target = 'Journal :' }
            [pscustomobject]@{ Source = 'Odroczone:'; Target = 'Deferred:' }
            [pscustomobject]@{ Source = 'Poprawiono'; Target = 'Improved' }
            [pscustomobject]@{ Source = 'Pominieto.'; Target = 'Skipped.' }
            [pscustomobject]@{ Source = 'Pominiete'; Target = 'Skipped' }
            [pscustomobject]@{ Source = 'Pominieto'; Target = 'Skipped' }
            [pscustomobject]@{ Source = 'pominieto'; Target = 'skipped' }
            [pscustomobject]@{ Source = 'ZASILANIE'; Target = 'POWER' }
            [pscustomobject]@{ Source = 'INTERFEJS'; Target = 'INTERFACE' }
            [pscustomobject]@{ Source = 'Agresywny'; Target = 'Aggressive' }
            [pscustomobject]@{ Source = 'Ryzykowny'; Target = 'Risky' }
            [pscustomobject]@{ Source = 'Zasilanie'; Target = 'Power' }
            [pscustomobject]@{ Source = 'Skan    :'; Target = 'Scan    :' }
            [pscustomobject]@{ Source = 'Roznica :'; Target = 'Diff    :' }
            [pscustomobject]@{ Source = 'Raport  :'; Target = 'Report  :' }
            [pscustomobject]@{ Source = 'Wyjscie :'; Target = 'Output :' }
            [pscustomobject]@{ Source = 'Zalecane:'; Target = 'Recommended:' }
            [pscustomobject]@{ Source = 'powinien'; Target = 'should' }
            [pscustomobject]@{ Source = 'Raporty:'; Target = 'Reports:' }
            [pscustomobject]@{ Source = 'zapisany'; Target = 'saved' }
            [pscustomobject]@{ Source = 'aktualny'; Target = 'up to date' }
            [pscustomobject]@{ Source = 'Folder :'; Target = 'Folder  :' }
            [pscustomobject]@{ Source = 'powinien'; Target = 'should' }
            [pscustomobject]@{ Source = 'Profil:'; Target = 'Profile:' }
            [pscustomobject]@{ Source = 'Uslugi:'; Target = 'Services:' }
            [pscustomobject]@{ Source = 'pomijam'; Target = 'skipping' }
            [pscustomobject]@{ Source = 'modulow'; Target = 'modules' }
            [pscustomobject]@{ Source = 'Sesja :'; Target = 'Session :' }
            [pscustomobject]@{ Source = 'Akcje :'; Target = 'Actions :' }
            [pscustomobject]@{ Source = 'Werdykt'; Target = 'Verdict' }
            [pscustomobject]@{ Source = 'Naprawa'; Target = 'Repair' }
            [pscustomobject]@{ Source = 'Sesja:'; Target = 'Session:' }
            [pscustomobject]@{ Source = 'Zmiany'; Target = 'Changes' }
            [pscustomobject]@{ Source = 'Profil'; Target = 'Profile' }
            [pscustomobject]@{ Source = 'dostep'; Target = 'access' }
            [pscustomobject]@{ Source = 'USLUGI'; Target = 'SERVICES' }
            [pscustomobject]@{ Source = 'Wysoki'; Target = 'High' }
            [pscustomobject]@{ Source = 'Sredni'; Target = 'Medium' }
            [pscustomobject]@{ Source = 'Zapis:'; Target = 'Output:' }
            [pscustomobject]@{ Source = 'Wynik:'; Target = 'Output:' }
            [pscustomobject]@{ Source = 'Uslugi'; Target = 'Services' }
            [pscustomobject]@{ Source = 'Tryb:'; Target = 'Mode:' }
            [pscustomobject]@{ Source = 'Bledy'; Target = 'Errors' }
            [pscustomobject]@{ Source = 'Siec:'; Target = 'Network:' }
            [pscustomobject]@{ Source = 'Wybor'; Target = 'Choice' }
            [pscustomobject]@{ Source = 'uslug'; Target = 'services' }
            [pscustomobject]@{ Source = 'Przed'; Target = 'Before' }
            [pscustomobject]@{ Source = 'Efekt'; Target = 'Effect' }
            [pscustomobject]@{ Source = 'SIEC'; Target = 'NETWORK' }
            [pscustomobject]@{ Source = 'Siec'; Target = 'Network' }
            [pscustomobject]@{ Source = 'TAK'; Target = 'YES' }
            [pscustomobject]@{ Source = 'NIE'; Target = 'NO' }
            [pscustomobject]@{ Source = 'dni'; Target = 'days' }
            [pscustomobject]@{ Source = 'Po'; Target = 'After' }
        )
    }
    elseif ($script:UILang -eq 'pl') {
        $map = @(
            [pscustomobject]@{ Source = 'v18 does not run broad Store, network, DISM/SFC or power reset repairs automatically. Those recipes are manual-only until later hardening.'; Target = 'v18 nie uruchamia automatycznie szerokich napraw Store, sieci, DISM/SFC ani resetu zasilania. Te przepisy sa manual-only do czasu dalszego hardeningu.' }
            [pscustomobject]@{ Source = 'One package: telemetry/WU/services/network/VBS. Usually 0-3%, sometimes 3-10% when VBS was limiting performance'; Target = 'Jeden pakiet: telemetria/WU/uslugi/siec/VBS. Zwykle 0-3%, czasem 3-10% gdy VBS blokowal wydajnosc' }
            [pscustomobject]@{ Source = 'Honest estimate: usually 0-3% FPS or less; 3-10% mainly happens when disabling VBS/HVCI helps a specific game.'; Target = 'Uczciwy szacunek: zwykle 0-3% FPS lub mniej; 3-10% glownie wtedy, gdy wylaczenie VBS/HVCI pomaga konkretnej grze.' }
            [pscustomobject]@{ Source = 'No post-optimize verdict yet. Run Optimize/Guarded Apply, then Analyze will show the before/after result here.'; Target = 'Nie ma jeszcze werdyktu po optymalizacji. Uruchom Optimize/Guarded Apply, potem Analyze pokaze tu wynik przed/po.' }
            [pscustomobject]@{ Source = 'Only options that this profile can actually touch are shown. Maximum remains explicitly aggressive.'; Target = 'Pokazuje tylko opcje, ktore ten profil faktycznie moze ruszac. Maximum pozostaje celowo agresywny.' }
            [pscustomobject]@{ Source = 'This command is read-only. Destructive Appx and Extreme Lab operations require explicit Advanced mode.'; Target = 'Ten tryb jest tylko do odczytu. Operacje destrukcyjne Appx i Extreme Lab wymagają jawnego trybu Advanced.' }
            [pscustomobject]@{ Source = 'Performance Feel Mode stays separate because it is a safe module, not part of the risky pack.'; Target = 'Performance Feel Mode zostaje osobno, bo to bezpieczny modul, nie czesc pakietu ryzyka.' }
            [pscustomobject]@{ Source = 'Preview mode is read-only. Recommended Fix was generated but no optimizations were applied.'; Target = 'Tryb podgladu jest tylko do odczytu. Wygenerowano Recommended Fix, ale nie zastosowano optymalizacji.' }
            [pscustomobject]@{ Source = 'Preview only: generate plan first. Re-run with -Execute to apply selected actions.'; Target = 'Preview tylko: najpierw wygeneruj plan. Uruchom ponownie z -Execute, aby zastosowac wybrane akcje.' }
            [pscustomobject]@{ Source = 'Engineering opinion: use it as a deliberate experiment, not as a default preset.'; Target = 'Opinia inzynierska: uzywaj jako swiadomego eksperymentu, nie jako domyslnego presetu.' }
            [pscustomobject]@{ Source = 'Profile Builder completed. Review JSON before copying into data\v18\profiles.'; Target = 'Kreator profilu zakonczony. Sprawdz JSON przed skopiowaniem do data\v18\profiles.' }
            [pscustomobject]@{ Source = 'Recipe [all/windows-update/store/network/power/system-image]'; Target = 'Przepis [all/windows-update/store/network/power/system-image]' }
            [pscustomobject]@{ Source = 'Run as admin before gaming. Closes only selected apps after confirmation.'; Target = 'Uruchom jako admin przed gra. Zamyka tylko wybrane aplikacje po potwierdzeniu.' }
            [pscustomobject]@{ Source = 'This command is read-only. It does not repair or change Windows Update.'; Target = 'Ten tryb jest tylko do odczytu. Nie naprawia ani nie zmienia Windows Update.' }
            [pscustomobject]@{ Source = 'Recommended Fix preview is read-only. No optimizations were applied.'; Target = 'Podglad Recommended Fix jest tylko do odczytu. Nie zastosowano optymalizacji.' }
            [pscustomobject]@{ Source = 'Smart Analysis is read-only. Review the generated plan before Apply.'; Target = 'Smart Analysis jest tylko do odczytu. Sprawdz wygenerowany plan przed Apply.' }
            [pscustomobject]@{ Source = 'WinTunePro v18 extreme/comprehensive plan preview completed.'; Target = 'Podglad planu extreme/comprehensive WinTunePro zakonczony.' }
            [pscustomobject]@{ Source = 'Gaming Session Helper - background processes that can be closed'; Target = 'Gaming Session Helper - procesy w tle do ewentualnego zamkniecia' }
            [pscustomobject]@{ Source = 'Done. After gaming, start apps normally from the Start menu.'; Target = 'Gotowe. Po grze odpal aplikacje normalnie z menu Start.' }
            [pscustomobject]@{ Source = 'WinTunePro v18 Recommended Fix preview completed.'; Target = 'Podglad Recommended Fix WinTunePro zakonczony.' }
            [pscustomobject]@{ Source = 'Re-run with -SessionId <id> -Create to generate a bundle.'; Target = 'Uruchom ponownie z -SessionId <id> -Create, aby wygenerowac paczke.' }
            [pscustomobject]@{ Source = 'Issue bundle v18 created locally. Review before sharing.'; Target = 'Pakiet diagnostyczny v18 utworzony lokalnie. Sprawdz przed udostepnieniem.' }
            [pscustomobject]@{ Source = 'Issue Bundle 2.0 created locally. Review before sharing.'; Target = 'Pakiet diagnostyczny 2.0 utworzony lokalnie. Sprawdz przed udostepnieniem.' }
            [pscustomobject]@{ Source = 'Mode plan is read-only. It does not apply optimizations.'; Target = 'Ten tryb jest tylko do odczytu. Nie stosuje optymalizacji.' }
            [pscustomobject]@{ Source = 'One YES/NO choice for a set of more aggressive changes.'; Target = 'Jeden wybor TAK/NIE dla zestawu bardziej agresywnych zmian.' }
            [pscustomobject]@{ Source = 'WinTunePro v18 Repair Center plan preview completed.'; Target = 'Podglad Centrum Naprawy preview WinTunePro zakonczony.' }
            [pscustomobject]@{ Source = 'no additional irreversible changes in the default flow'; Target = 'brak dodatkowych nieodwracalnych zmian w default flow' }
            [pscustomobject]@{ Source = 'WinTunePro v18 Windows Update Guard completed.'; Target = 'Ochrona Windows Update preview WinTunePro zakonczona.' }
            [pscustomobject]@{ Source = 'Animations off, visual effects minimized, Widgets off'; Target = 'Animacje off, efekty wizualne min, Widgets off' }
            [pscustomobject]@{ Source = 'Review heavy apps and try graceful close before force'; Target = 'Przeglad ciezkich aplikacji i proba lagodnego zamkniecia przed Force' }
            [pscustomobject]@{ Source = 'WinTunePro v18 Repair Center apply completed.'; Target = 'Apply Centrum Naprawy preview WinTunePro zakonczony.' }
            [pscustomobject]@{ Source = 'laptop - skipping aggressive network driver tuning'; Target = 'laptop - pomijam agresywny tuning sterownikow sieciowych' }
            [pscustomobject]@{ Source = 'Measuring pressure with Get-Counter for 8 seconds'; Target = 'Pomiar pressure przez Get-Counter przez 8 sekund' }
            [pscustomobject]@{ Source = 'press Enter to skip, D to view full documentation'; Target = 'nacisnij Enter aby pominac, D aby zobaczyc pelna dokumentacje' }
            [pscustomobject]@{ Source = 'WinTunePro v18 Recommended Fix preview completed.'; Target = 'Podglad zalecanej naprawy WinTunePro zakonczony.' }
            [pscustomobject]@{ Source = '--- Conscious risky options for this profile ---'; Target = '--- Swiadome opcje ryzykowne dla tego profilu ---' }
            [pscustomobject]@{ Source = 'Performance Session plan created. Preview-first.'; Target = 'Plan sesji wydajnosci utworzony. Najpierw podglad.' }
            [pscustomobject]@{ Source = 'Benchmark / Latency baseline completed. Samples:'; Target = 'Benchmark / bazowy pomiar opoznien zakonczony. Probki:' }
            [pscustomobject]@{ Source = 'Review this archive before sharing it publicly.'; Target = 'Sprawdz to archiwum przed publicznym udostepnieniem.' }
            [pscustomobject]@{ Source = 'Windows Update Guard v18 completed. Read-only.'; Target = 'Ochrona Windows Update v18 zakonczona. Tylko odczyt.' }
            [pscustomobject]@{ Source = 'WinTunePro v18 Trust & Policy Check completed.'; Target = 'Kontrola zaufania i zasad WinTunePro zakonczona.' }
            [pscustomobject]@{ Source = 'High Performance, Fast Startup off, CPU policy'; Target = 'High Performance, Fast Startup off, polityka CPU' }
            [pscustomobject]@{ Source = 'Enable Performance Feel Mode for this profile'; Target = 'Wlaczyc Performance Feel Mode dla tego profilu' }
            [pscustomobject]@{ Source = 'Enable the whole Risk Pack for this profile?'; Target = 'Wlaczyc caly Pakiet Ryzyka dla tego profilu?' }
            [pscustomobject]@{ Source = 'Advanced: Cross-session benchmark comparison'; Target = 'Zaawansowane: porownanie benchmarkow miedzy sesjami' }
            [pscustomobject]@{ Source = '==> Measuring system BEFORE optimization...'; Target = '==> Pomiar systemu PRZED optymalizacja...' }
            [pscustomobject]@{ Source = '--- OPTIONAL COMBINED MODULE: RISK PACK ---'; Target = '--- OPCJONALNY MODUL ZBIORCZY: PAKIET RYZYKA ---' }
            [pscustomobject]@{ Source = 'WinTunePro v18 mode plan completed.'; Target = 'Podglad planu trybu WinTunePro zakonczony.' }
            [pscustomobject]@{ Source = '==> Measuring system AFTER optimization...'; Target = '==> Pomiar systemu PO optymalizacji...' }
            [pscustomobject]@{ Source = 'Appx Reinstall Center plan created. Items:'; Target = 'Plan Centrum reinstalacji Appx utworzony. Pozycje:' }
            [pscustomobject]@{ Source = 'WinTunePro v18 release check completed.'; Target = 'Kontrola wydania WinTunePro zakończona.' }
            [pscustomobject]@{ Source = 'Close these processes before gaming? [y/N]'; Target = 'Zamknac te procesy przed gra? [t/N]' }
            [pscustomobject]@{ Source = 'Risk Pack enabled as one combined module.'; Target = 'Pakiet Ryzyka wlaczony jako jeden modul zbiorczy.' }
            [pscustomobject]@{ Source = 'WinTunePro v18 Smart Analysis completed.'; Target = 'Inteligentna analiza WinTunePro zakonczona.' }
            [pscustomobject]@{ Source = 'WinTunePro v18 guarded apply completed.'; Target = 'Kontrolowane zastosowanie WinTunePro zakonczone.' }
            [pscustomobject]@{ Source = 'WinTunePro v18 apply completed.'; Target = 'Podglad apply WinTunePro zakonczony.' }
            [pscustomobject]@{ Source = 'advanced report implementation layer'; Target = 'pelna warstwa zaawansowanego raportu' }
            [pscustomobject]@{ Source = 'laptop - keeping VBS/HVCI for safety'; Target = 'laptop - VBS/HVCI zostawiam dla bezpieczenstwa' }
            [pscustomobject]@{ Source = 'Repair Center v18 preview completed.'; Target = 'Podglad Centrum Naprawy v18 zakonczony.' }
            [pscustomobject]@{ Source = 'Smart Analysis Engine v18 completed.'; Target = 'Silnik inteligentnej analizy v18 zakonczony.' }
            [pscustomobject]@{ Source = 'No typical heavy processes to close.'; Target = 'Brak typowych ciezkich procesow do zamkniecia.' }
            [pscustomobject]@{ Source = 'WinTunePro v18 issue bundle created.'; Target = 'Pakiet diagnostyczny WinTunePro utworzony.' }
            [pscustomobject]@{ Source = 'Repair Center v18 apply completed.'; Target = 'Zastosowanie Centrum Naprawy v18 zakonczone.' }
            [pscustomobject]@{ Source = 'full report regardless of profile'; Target = 'pelny raport niezaleznie od profilu' }
            [pscustomobject]@{ Source = 'Advanced: DPC Latency measurement'; Target = 'Zaawansowane: pomiar latencji DPC' }
            [pscustomobject]@{ Source = 'WinTunePro v18 plan preview completed.'; Target = 'Podglad WinTunePro zakonczony.' }
            [pscustomobject]@{ Source = 'Post-restart validation scheduled'; Target = 'Walidacja po restarcie zaplanowana' }
            [pscustomobject]@{ Source = 'Invalid answer. Enter T/N or Y/N.'; Target = 'Nieprawidlowa odpowiedz. Wpisz T/N albo Y/N.' }
            [pscustomobject]@{ Source = 'no NVIDIA/AMD GPU cache to clean'; Target = 'brak NVIDIA/AMD GPU cache do czyszczenia' }
            [pscustomobject]@{ Source = 'you can disable the items below'; Target = 'mozesz wylaczyc ponizsze pozycje' }
            [pscustomobject]@{ Source = 'Advanced: CIS Security Baseline'; Target = 'Zaawansowane: bazowa kontrola bezpieczenstwa CIS' }
            [pscustomobject]@{ Source = 'Advanced Recovery plan created.'; Target = 'Plan zaawansowanego odzyskiwania utworzony.' }
            [pscustomobject]@{ Source = 'Last optimization result found:'; Target = 'Znaleziono wynik ostatniej optymalizacji:' }
            [pscustomobject]@{ Source = 'Restart required after session'; Target = 'Wymagany restart po sesji' }
            [pscustomobject]@{ Source = 'High/Ultimate Performance plan'; Target = 'Plan High/Ultimate Performance' }
            [pscustomobject]@{ Source = 'REQUIRED for full tweak effect'; Target = 'WYMAGANY dla pelnego efektu tweakow' }
            [pscustomobject]@{ Source = 'Selective Apply v18 completed.'; Target = 'Selektywne zastosowanie v18 zakonczone.' }
            [pscustomobject]@{ Source = 'Explain Mode generated. Items:'; Target = 'Tryb wyjasnien wygenerowany. Pozycje:' }
            [pscustomobject]@{ Source = '66-item catalog + safe report'; Target = 'katalog 66 pozycji + bezpieczny raport' }
            [pscustomobject]@{ Source = 'TEMP and Windows\Temp cleanup'; Target = 'TEMP i Windows\Temp czyszczenie' }
            [pscustomobject]@{ Source = 'Advanced: NUMA / CPU Topology'; Target = 'Zaawansowane: NUMA / topologia CPU' }
            [pscustomobject]@{ Source = 'system restore point created'; Target = 'punkt przywracania systemu utworzony' }
            [pscustomobject]@{ Source = 'What it can break or worsen:'; Target = 'Co moze zepsuc lub pogorszyc:' }
            [pscustomobject]@{ Source = 'Performance Feel Mode (safe)'; Target = 'Performance Feel Mode (bezpieczny)' }
            [pscustomobject]@{ Source = 'MPO disabled (less stutter)'; Target = 'MPO wylaczony (mniej stutterow)' }
            [pscustomobject]@{ Source = 'Taskbar animations disabled'; Target = 'Animacje taskbar wylaczone' }
            [pscustomobject]@{ Source = 'full picture after restart'; Target = 'pelny obraz po restarcie' }
            [pscustomobject]@{ Source = 'System Performance Verdict'; Target = 'Wynik systemu' }
            [pscustomobject]@{ Source = 'MDM/Intune-managed system'; Target = 'system zarzadzany przez MDM/Intune' }
            [pscustomobject]@{ Source = 'NEW / What changed in v18'; Target = 'NOWE / Co nowego w v18' }
            [pscustomobject]@{ Source = 'No clear stutter sources'; Target = 'Brak wyraznych zrodel stutterow' }
            [pscustomobject]@{ Source = 'Startup items for review'; Target = 'Autostart do przegladu' }
            [pscustomobject]@{ Source = 'Creating analysis report'; Target = 'Tworzenie raportu analizy' }
            [pscustomobject]@{ Source = 'Visual effects minimized'; Target = 'Efekty wizualne zminimalizowane' }
            [pscustomobject]@{ Source = 'Adapter power saving off'; Target = 'Oszczedzanie energii adapterow off' }
            [pscustomobject]@{ Source = 'GPU shader cache cleaned'; Target = 'Cache shader GPU wyczyszczony' }
            [pscustomobject]@{ Source = 'Mode plan v18 completed:'; Target = 'Plan trybu v18 utworzony:' }
            [pscustomobject]@{ Source = 'TECHNICAL DOCUMENTATION'; Target = 'DOKUMENTACJA TECHNICZNA' }
            [pscustomobject]@{ Source = 'Press Enter to continue'; Target = 'Nacisnij Enter aby kontynuowac' }
            [pscustomobject]@{ Source = 'Temporary files removed'; Target = 'Pliki tymczasowe usuniete' }
            [pscustomobject]@{ Source = 'Rollback v18 completed.'; Target = 'Rollback v18 zakonczony.' }
            [pscustomobject]@{ Source = 'v18 release check completed.'; Target = 'Kontrola wydania v18 zakończona.' }
            [pscustomobject]@{ Source = 'Available v18 sessions:'; Target = 'Dostepne sesje v18:' }
            [pscustomobject]@{ Source = 'Self-Test / Diagnostics'; Target = 'Autotest / Diagnostyka' }
            [pscustomobject]@{ Source = 'Reports: snapshot diff'; Target = 'Raporty: roznica snapshot' }
            [pscustomobject]@{ Source = 'requires dedicated GPU'; Target = 'wymaga dedykowanego GPU' }
            [pscustomobject]@{ Source = 'Partially irreversible'; Target = 'Nieodwracalne czesciowo' }
            [pscustomobject]@{ Source = 'CPU priority for games'; Target = 'Priorytet CPU dla gier' }
            [pscustomobject]@{ Source = 'No v18 sessions found.'; Target = 'Nie znaleziono sesji v18.' }
            [pscustomobject]@{ Source = 'Fast Startup disabled'; Target = 'Fast Startup wylaczony' }
            [pscustomobject]@{ Source = 'Advanced diagnostics'; Target = 'Zaawansowana diagnostyka' }
            [pscustomobject]@{ Source = 'Still limiting score'; Target = 'Nadal ogranicza wynik' }
            [pscustomobject]@{ Source = 'Settings / Interface'; Target = 'Ustawienia / Interfejs' }
            [pscustomobject]@{ Source = 'no typical overlays'; Target = 'brak typowych overlayi' }
            [pscustomobject]@{ Source = 'Suggested profile :'; Target = 'Profil sugerowany :' }
            [pscustomobject]@{ Source = 'Profile candidates:'; Target = 'Kandydaci profilu:' }
            [pscustomobject]@{ Source = 'Rollback readiness:'; Target = 'Gotowosc rollbacku:' }
            [pscustomobject]@{ Source = 'Candidate profiles:'; Target = 'Kandydaci profili:' }
            [pscustomobject]@{ Source = 'skipping on laptop'; Target = 'pomijam na laptopie' }
            [pscustomobject]@{ Source = 'no files / skipped'; Target = 'brak plikow / pominiete' }
            [pscustomobject]@{ Source = 'Detected traits  :'; Target = 'Wykryte cechy  :' }
            [pscustomobject]@{ Source = 'Policy conflicts :'; Target = 'Konflikty zasad :' }
            [pscustomobject]@{ Source = 'NoMeasurableChange'; Target = 'Brak mierzalnej zmiany' }
            [pscustomobject]@{ Source = 'Game Mode enabled'; Target = 'Game Mode wlaczony' }
            [pscustomobject]@{ Source = 'Game DVR disabled'; Target = 'Game DVR wylaczony' }
            [pscustomobject]@{ Source = 'DNS cache flushed'; Target = 'Cache DNS wyczyszczony' }
            [pscustomobject]@{ Source = 'MEMORY / HARDWARE'; Target = 'PAMIEC / SPRZET' }
            [pscustomobject]@{ Source = 'UnsupportedApply:'; Target = 'Nieobslugiwane apply:' }
            [pscustomobject]@{ Source = 'Why not Maximum :'; Target = 'Dlaczego nie Maximum :' }
            [pscustomobject]@{ Source = 'Restart required'; Target = 'Restart wymagany' }
            [pscustomobject]@{ Source = 'no dedicated GPU'; Target = 'brak dedykowanego GPU' }
            [pscustomobject]@{ Source = 'Widgets disabled'; Target = 'Widgets wylaczone' }
            [pscustomobject]@{ Source = 'CLEANUP / REPAIR'; Target = 'CZYSZCZENIE / NAPRAWA' }
            [pscustomobject]@{ Source = 'What it enables:'; Target = 'Co wlacza:' }
            [pscustomobject]@{ Source = 'Not recommended:'; Target = 'Niezalecane:' }
            [pscustomobject]@{ Source = 'ConsentRequired:'; Target = 'Wymaga zgody:' }
            [pscustomobject]@{ Source = 'SESSION SUMMARY'; Target = 'PODSUMOWANIE SESJI' }
            [pscustomobject]@{ Source = 'Hyper-V enabled'; Target = 'Hyper-V wlaczony' }
            [pscustomobject]@{ Source = 'XMP/EXPO active'; Target = 'XMP/EXPO aktywne' }
            [pscustomobject]@{ Source = 'Voice Assistant'; Target = 'Asystent glosowy' }
            [pscustomobject]@{ Source = 'Done! Reports:'; Target = 'Gotowe! Raporty:' }
            [pscustomobject]@{ Source = 'checks passed'; Target = 'sprawdzen zdalo' }
            [pscustomobject]@{ Source = 'Needs restart'; Target = 'Wymaga restartu' }
            [pscustomobject]@{ Source = 'Experimental'; Target = 'Eksperymentalne' }
            [pscustomobject]@{ Source = 'normal level'; Target = 'prawidlowy poziom' }
            [pscustomobject]@{ Source = 'desktop only'; Target = 'tylko desktop' }
            [pscustomobject]@{ Source = 'System timer'; Target = 'Timer systemowy' }
            [pscustomobject]@{ Source = 'were running'; Target = 'byly uruchomione' }
            [pscustomobject]@{ Source = 'not executed'; Target = 'nie wykonywano' }
            [pscustomobject]@{ Source = 'UI interface'; Target = 'Interfejs UI' }
            [pscustomobject]@{ Source = 'HTML report:'; Target = 'Raport HTML:' }
            [pscustomobject]@{ Source = 'SYSTEM SCORE'; Target = 'WYNIK SYSTEMU' }
            [pscustomobject]@{ Source = 'Bottlenecks:'; Target = 'Ograniczenia:' }
            [pscustomobject]@{ Source = 'Recommended:'; Target = 'Zalecane:' }
            [pscustomobject]@{ Source = 'Experimental'; Target = 'Eksperymentalny' }
            [pscustomobject]@{ Source = 'Validation:'; Target = 'Walidacja:' }
            [pscustomobject]@{ Source = 'run Analyze'; Target = 'uruchom Analyze' }
            [pscustomobject]@{ Source = 'Interface:'; Target = 'Interfejs:' }
            [pscustomobject]@{ Source = 'key tweaks'; Target = 'kluczowe tweaki' }
            [pscustomobject]@{ Source = 'GPU driver'; Target = 'Sterownik GPU' }
            [pscustomobject]@{ Source = 'up to date'; Target = 'aktualny' }
            [pscustomobject]@{ Source = 'Aggressive'; Target = 'Agresywny' }
            [pscustomobject]@{ Source = 'Recommend:'; Target = 'Rekomendacja:' }
            [pscustomobject]@{ Source = 'Spec Sheet'; Target = 'Karta specyfikacji' }
            [pscustomobject]@{ Source = 'Services:'; Target = 'Uslugi:' }
            [pscustomobject]@{ Source = 'completed'; Target = 'zakonczona' }
            [pscustomobject]@{ Source = 'Disabled:'; Target = 'Wylaczono:' }
            [pscustomobject]@{ Source = 'stability'; Target = 'stabilnosc' }
            [pscustomobject]@{ Source = 'INTERFACE'; Target = 'INTERFEJS' }
            [pscustomobject]@{ Source = 'Optimized'; Target = 'Zoptymalizowano' }
            [pscustomobject]@{ Source = 'Session :'; Target = 'Sesja :' }
            [pscustomobject]@{ Source = 'Folder  :'; Target = 'Folder :' }
            [pscustomobject]@{ Source = 'Scan    :'; Target = 'Skan    :' }
            [pscustomobject]@{ Source = 'Journal :'; Target = 'Dziennik :' }
            [pscustomobject]@{ Source = 'After   :'; Target = 'Po zmianach:' }
            [pscustomobject]@{ Source = 'Diff    :'; Target = 'Roznica :' }
            [pscustomobject]@{ Source = 'Report  :'; Target = 'Raport  :' }
            [pscustomobject]@{ Source = 'Warnings:'; Target = 'Ostrzezenia:' }
            [pscustomobject]@{ Source = 'Optional:'; Target = 'Opcjonalne:' }
            [pscustomobject]@{ Source = 'Deferred:'; Target = 'Odroczone:' }
            [pscustomobject]@{ Source = 'Actions :'; Target = 'Akcje :' }
            [pscustomobject]@{ Source = 'Hardening'; Target = 'Utwardzanie zabezpieczen' }
            [pscustomobject]@{ Source = 'Risk Pack'; Target = 'Pakiet Ryzyka' }
            [pscustomobject]@{ Source = 'Risk Pack'; Target = 'Pakiet ryzyka' }
            [pscustomobject]@{ Source = 'powinien'; Target = 'powinien' }
            [pscustomobject]@{ Source = 'Profile:'; Target = 'Profil:' }
            [pscustomobject]@{ Source = 'Session:'; Target = 'Sesja:' }
            [pscustomobject]@{ Source = 'Reports:'; Target = 'Raporty:' }
            [pscustomobject]@{ Source = 'Warnings'; Target = 'Ostrzezenia' }
            [pscustomobject]@{ Source = 'Network:'; Target = 'Siec:' }
            [pscustomobject]@{ Source = 'Cleanup:'; Target = 'Czyszczenie:' }
            [pscustomobject]@{ Source = 'skipping'; Target = 'pomijam' }
            [pscustomobject]@{ Source = 'SERVICES'; Target = 'USLUGI' }
            [pscustomobject]@{ Source = 'services'; Target = 'uslug' }
            [pscustomobject]@{ Source = 'Services'; Target = 'Uslugi' }
            [pscustomobject]@{ Source = 'Output :'; Target = 'Wyjscie :' }
            [pscustomobject]@{ Source = 'Failed :'; Target = 'Niepowodzenia :' }
            [pscustomobject]@{ Source = 'Blocked:'; Target = 'Zablokowane:' }
            [pscustomobject]@{ Source = 'Improved'; Target = 'Poprawiono' }
            [pscustomobject]@{ Source = 'Skipped.'; Target = 'Pominieto.' }
            [pscustomobject]@{ Source = 'Services'; Target = 'Uslugi' }
            [pscustomobject]@{ Source = 'Skipped'; Target = 'Pominiete' }
            [pscustomobject]@{ Source = 'Changes'; Target = 'Zmiany' }
            [pscustomobject]@{ Source = 'Skipped'; Target = 'Pominieto' }
            [pscustomobject]@{ Source = 'skipped'; Target = 'pominieto' }
            [pscustomobject]@{ Source = 'Profile'; Target = 'Profil' }
            [pscustomobject]@{ Source = 'NETWORK'; Target = 'SIEC' }
            [pscustomobject]@{ Source = 'Stopped'; Target = 'Zatrzymano' }
            [pscustomobject]@{ Source = 'modules'; Target = 'modulow' }
            [pscustomobject]@{ Source = 'Network'; Target = 'Siec' }
            [pscustomobject]@{ Source = 'Cleanup'; Target = 'Czyszczenie' }
            [pscustomobject]@{ Source = 'Output:'; Target = 'Zapis:' }
            [pscustomobject]@{ Source = 'Output:'; Target = 'Wynik:' }
            [pscustomobject]@{ Source = 'Verdict'; Target = 'Werdykt' }
            [pscustomobject]@{ Source = 'Network'; Target = 'Siec' }
            [pscustomobject]@{ Source = 'Errors'; Target = 'Bledy' }
            [pscustomobject]@{ Source = 'Power:'; Target = 'Zasilanie:' }
            [pscustomobject]@{ Source = 'Choice'; Target = 'Wybor' }
            [pscustomobject]@{ Source = 'access'; Target = 'dostep' }
            [pscustomobject]@{ Source = 'UPDATE'; Target = 'ZAKTUALIZUJ' }
            [pscustomobject]@{ Source = 'Medium'; Target = 'Sredni' }
            [pscustomobject]@{ Source = 'Repair'; Target = 'Naprawa' }
            [pscustomobject]@{ Source = 'Before'; Target = 'Przed' }
            [pscustomobject]@{ Source = 'Effect'; Target = 'Efekt' }
            [pscustomobject]@{ Source = 'Repair'; Target = 'Naprawa' }
            [pscustomobject]@{ Source = 'should'; Target = 'powinien' }
            [pscustomobject]@{ Source = 'Mode:'; Target = 'Tryb:' }
            [pscustomobject]@{ Source = 'saved'; Target = 'zapisany' }
            [pscustomobject]@{ Source = 'POWER'; Target = 'ZASILANIE' }
            [pscustomobject]@{ Source = 'Risky'; Target = 'Ryzykowny' }
            [pscustomobject]@{ Source = 'Power'; Target = 'Zasilanie' }
            [pscustomobject]@{ Source = 'After'; Target = 'Po' }
            [pscustomobject]@{ Source = 'days'; Target = 'dni' }
            [pscustomobject]@{ Source = 'Safe'; Target = 'Bezpieczny' }
            [pscustomobject]@{ Source = 'High'; Target = 'Wysoki' }
            [pscustomobject]@{ Source = 'Boot'; Target = 'Start systemu' }
            [pscustomobject]@{ Source = 'YES'; Target = 'TAK' }
            [pscustomobject]@{ Source = 'NO'; Target = 'NIE' }
        )
    }
    # Stage25: report/status vocabulary. Keep these as phrases or whole-token labels only.
    if ($script:UILang -eq 'en') {
        $map += @(
            [pscustomobject]@{ Source = 'nie wykonywano'; Target = 'not executed' }
            [pscustomobject]@{ Source = 'brak zmian wymaganych'; Target = 'no changes needed' }
            [pscustomobject]@{ Source = 'nie dotyczy'; Target = 'not applicable' }
            [pscustomobject]@{ Source = 'ustalenie audytu'; Target = 'audit finding' }
            [pscustomobject]@{ Source = 'to nie jest blad programu'; Target = 'this is not a program error' }
            [pscustomobject]@{ Source = 'wymaga NVIDIA + Experimental + desktop'; Target = 'requires NVIDIA + Experimental + desktop' }
            [pscustomobject]@{ Source = 'Centrum naprawy / nie wykonywano'; Target = 'Repair Center / not executed' }
            [pscustomobject]@{ Source = 'nie zweryfikowano'; Target = 'not verified' }
        )
    } else {
        $map += @(
            [pscustomobject]@{ Source = 'Power: High Performance + CPU policy (AC)'; Target = 'Zasilanie: High Performance + polityka CPU (AC)' }
            [pscustomobject]@{ Source = 'Interface: disable animations and visual effects'; Target = 'Interfejs: wylaczenie animacji i efektow wizualnych' }
            [pscustomobject]@{ Source = 'Gaming: Game Mode, DVR off, CPU priority'; Target = 'Gaming: Game Mode, DVR off, priorytet procesora' }
            [pscustomobject]@{ Source = 'GPU: shader cache, TDR, driver tweaks'; Target = 'GPU: shader cache, TDR, tweaki sterownika' }
            [pscustomobject]@{ Source = 'Timer: global 0.5ms system timer request (GlobalTimerResolutionRequests)'; Target = 'Timer: globalne zadanie timera systemowego 0.5 ms (GlobalTimerResolutionRequests)' }
            [pscustomobject]@{ Source = 'Network: disable adapter power saving'; Target = 'Siec: wylaczenie oszczedzania energii adapterow' }
            [pscustomobject]@{ Source = 'Network: flush DNS cache'; Target = 'Siec: wyczyszczenie pamieci DNS' }
            [pscustomobject]@{ Source = 'Services: background service tuning'; Target = 'Uslugi: optymalizacja uslug w tle' }
            [pscustomobject]@{ Source = 'Cleanup: temporary folders'; Target = 'Czyszczenie: foldery tymczasowe' }
            [pscustomobject]@{ Source = 'Gaming Session: review and close heavy background applications'; Target = 'Sesja gamingowa: przeglad i zamkniecie ciezkich aplikacji w tle' }
            [pscustomobject]@{ Source = 'not executed'; Target = 'nie wykonywano' }
            [pscustomobject]@{ Source = 'no changes needed'; Target = 'brak zmian wymaganych' }
            [pscustomobject]@{ Source = 'not applicable'; Target = 'nie dotyczy' }
            [pscustomobject]@{ Source = 'audit finding'; Target = 'ustalenie audytu' }
            [pscustomobject]@{ Source = 'this is not a program error'; Target = 'to nie jest blad programu' }
            [pscustomobject]@{ Source = 'requires NVIDIA + Experimental + desktop'; Target = 'wymaga NVIDIA + Experimental + desktop' }
            [pscustomobject]@{ Source = 'Repair Center / not executed'; Target = 'Centrum naprawy / nie wykonywano' }
            [pscustomobject]@{ Source = 'not verified'; Target = 'nie zweryfikowano' }
        )
    }

    foreach ($pair in @($map | Sort-Object { ([string]$_.Source).Length } -Descending)) {
        try {
            if ($null -eq $pair) { continue }
            $source = [string]$pair.Source
            $target = [string]$pair.Target
            if ([string]::IsNullOrEmpty($source)) { continue }
            if (-not $result.Contains($source)) { continue }

            # Stage23 hardening:
            # Plain .Replace() is safe for full phrases, but it is not safe for short
            # words or labels. It previously corrupted terms such as Power,
            # Policies, Post-restart, Porownanie and Profile. For single-token
            # alpha/numeric strings, replace
            # only whole tokens. This keeps legacy UI translation useful without
            # corrupting technical words, paths or identifiers.
            if ($source -match '^[\p{L}\p{Nd}_]+$') {
                # Stage26: avoid lookaround regex syntax here. Script Doctor treats
                # regex question-mark constructs on the same line as .NET static access
                # as a PS7 ternary risk for PS5 packages. Capture explicit boundaries
                # instead; replacement keeps the boundary characters untouched.
                $pattern = '(^|[^\p{L}\p{Nd}_])(' + [System.Text.RegularExpressions.Regex]::Escape($source) + ')($|[^\p{L}\p{Nd}_])'
                $evaluator = [System.Text.RegularExpressions.MatchEvaluator]{
                    param($m)
                    return ($m.Groups[1].Value + $target + $m.Groups[3].Value)
                }
                $result = [System.Text.RegularExpressions.Regex]::Replace($result, $pattern, $evaluator)
            }
            else {
                $result = $result.Replace($source, $target)
            }
        }
        catch {
            $null = $_
        }
    }
    # AUDIT: RC4-08 - old Polish console texts get their Polish letters back (whole words, PolishText.ps1).
    if ($script:UILang -eq 'pl' -and $ExecutionContext.SessionState.PSVariable.GetValue('WtpPolishLetterRegex')) { $result = ConvertTo-WtpPolishLetters -Text $result }
    return $result
}

function Read-WtpInput {
    <#
      The single interactive input boundary. Legacy engine functions call this
      instead of Read-Host, so a non-interactive caller either receives the
      explicit default or a typed exception - it is never left waiting on stdin.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)][string]$Prompt = '',
        [switch]$AsSecureString,
        [string]$Default = '',
        [switch]$AllowEmpty
    )
    if ([bool]$script:WtpNonInteractive) {
        if ($PSBoundParameters.ContainsKey('Default')) {
            if ($AsSecureString) { throw 'Non-interactive secure input cannot be supplied as a plain-text default.' }
            return $Default
        }
        throw [System.InvalidOperationException]::new(
            (UI 'Ta funkcja wymaga interaktywnego wejscia, a sesja jest nieinteraktywna: ' 'This function requires interactive input but the session is non-interactive: ') + $Prompt
        )
    }
    if (-not [string]::IsNullOrEmpty($Prompt)) {
        # AUDIT: N3 - Write-WtpConsole never existed; the fallback is the host's own output.
        try { [Console]::Write($Prompt) } catch { Write-Host $Prompt -NoNewline }
    }
    if ($AsSecureString) {
        if ($Host.UI -and $Host.UI.PSObject.Methods['ReadLineAsSecureString']) { return $Host.UI.ReadLineAsSecureString() }
        throw [System.InvalidOperationException]::new('This host does not support secure interactive input.')
    }
    $line = ''
    if ([Console]::IsInputRedirected) { $line = [Console]::ReadLine() }
    elseif ($Host.UI -and $Host.UI.PSObject.Methods['ReadLine']) { $line = $Host.UI.ReadLine() }
    else { $line = [Console]::ReadLine() }
    if ($null -eq $line) { $line = '' }
    if ([string]::IsNullOrEmpty($line) -and $PSBoundParameters.ContainsKey('Default')) { return $Default }
    return [string]$line
}

function Write-Host {
    <#
      WinTunePro console boundary. Every user-visible host message passes through the
      same PL/EN converter, including legacy modules that still call Write-Host directly.
      The implementation forwards to the fully-qualified built-in cmdlet to avoid recursion.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position=0, ValueFromPipeline=$true, ValueFromRemainingArguments=$true)]
        [AllowNull()]
        [object[]]$Object,
        [switch]$NoNewline,
        [object]$Separator = ' ',
        [ConsoleColor]$ForegroundColor,
        [ConsoleColor]$BackgroundColor
    )
    process {
        $parts = @($Object | ForEach-Object {
            if ($null -eq $_) { '' } else { [string]$_ }
        })
        $text = $parts -join [string]$Separator
        if ([bool]$script:WtpSuppressConsole) {
            # Headless callers get data through return values/JSON; console prose is
            # demoted to the log so it cannot corrupt machine-readable output.
            try { if (Get-Command Write-Log -ErrorAction SilentlyContinue) { Write-Log $text -Level 'INFO' } } catch { $null = $_ }
            return
        }
        $parameters = @{}
        if ($NoNewline) { $parameters.NoNewline = $true }
        if ($PSBoundParameters.ContainsKey('ForegroundColor')) { $parameters.ForegroundColor = $ForegroundColor }
        if ($PSBoundParameters.ContainsKey('BackgroundColor')) { $parameters.BackgroundColor = $BackgroundColor }
        Microsoft.PowerShell.Utility\Write-Host -Object (Convert-WtpUiText -Text $text) @parameters
    }
}

function T {
    # STAGE3 v14.2: UI string lookup. Falls back to English, then to the key itself - never throws.
    param([Parameter(Mandatory)][string]$Key, [object[]]$FmtArgs)
    $table = $script:Strings[$script:UILang]
    if ($table -and $table.ContainsKey($Key)) {
        $s = $table[$Key]
    }
    elseif ($script:Strings['en'].ContainsKey($Key)) {
        $s = $script:Strings['en'][$Key]
    }
    else {
        $s = $Key
    }
    if ($FmtArgs -and $FmtArgs.Count -gt 0) { try { return ($s -f $FmtArgs) } catch { return $s } }
    return $s
}
