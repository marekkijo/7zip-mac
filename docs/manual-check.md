# Ręczne sprawdzenie poprawek (punkty 1–11 i edycja plików w archiwach)

Aplikacja: `build/rel/Build/Products/Release/7-Zip.app` (wariant Full),
wariant Lite: `build/rel/Build/Products/Release-Lite/7-Zip.app`.
Przed startem zamknij stare kopie („7-Zip Manager.app”) i uruchom:

```bash
Tools/clean_registrations.sh build/rel/Build/Products/Release/7-Zip.app
```

```bash
killall Finder; killall Dock
```

Pliki do testów:

```bash
mkdir -p ~/Desktop/7zm-test/src/folder && cd ~/Desktop/7zm-test
echo "hello" > src/a.txt; echo "world" > src/folder/b.txt
(cd src && 7zz a ../inner.zip a.txt) && cp inner.zip src/
7zz a test.7z ./src/*
7zz a -ms=on solid.7z ./src/*
```

## 1. Ikona Graphite w Docku
1. Settings › General › Appearance: **Graphite**.
2. ✅ Ikona w Docku jest grafitowa (nie biała), także po ponownym uruchomieniu.

## 2. Archiwum w archiwum (jak w Windows)
1. Otwórz `test.7z`, kliknij dwukrotnie `inner.zip`.
2. ✅ To samo okno; pasek ścieżki: `test.7z › inner.zip`; brak banera „tylko do odczytu”.
3. Przeciągnij dowolny plik do okna (Add). ✅ Plik jest w `inner.zip`; po wyjściu (Up) `inner.zip` w `test.7z` też go zawiera (sprawdź `7zz l` po wypakowaniu).
4. Kliknij dwukrotnie `a.txt` wewnątrz `inner.zip`, zmień tekst w edytorze, ⌘S.
5. ✅ Od razu pytanie „File “a.txt” was modified… update it in the archive “test.7z”?” z polem **Update automatically without asking**. **Update** aktualizuje cały łańcuch naraz (a.txt → inner.zip → test.7z).
6. Powtórz z `solid.7z` (wewnątrz `inner.zip`). ✅ Komunikat mówi, że całe archiwum trzeba skompresować od nowa.
7. Zaznacz checkbox i **Update**. ✅ Settings › Advanced › *Editing files in archives*: włączył się przełącznik dla tej kategorii (zip/non-solid → „easy”, solid 7z → „full repack”). Kolejny ⌘S aktualizuje bez pytania.
8. Wyłącz oba przełączniki. Edytuj plik, ⌘S, wybierz **Don't Update**, potem zamknij okno archiwum (lub ⌘Q).
9. ✅ Ostrzeżenie „Some edited files were not saved…” z **Update Archive / Discard Changes / Cancel**; każda opcja robi to, co mówi.

## 3. CRC SHA
1. Menu **File › CRC SHA › SHA-256** bez otwartego archiwum → wybierz pliki. Także prawy klik w oknie archiwum → **CRC SHA**.
2. ✅ Tabela **Name | Hash | Size**; ⌘C kopiuje zaznaczone, **Copy All** wszystko.

## 4. Przycisk Pause/Continue
1. Spakuj duży folder (np. `/Applications/Xcode.app` do `x.7z`), kliknij **Pause**, potem **Continue**.
2. ✅ Przycisk nie zmienia szerokości.

## 5. Nazwa „7-Zip”
1. ✅ W Docku, menu i Finderze aplikacja nazywa się **7-Zip**; plik to `7-Zip.app`.
2. About 7-Zip. ✅ „Unofficial macOS front-end using the 7-Zip engine by Igor Pavlov”.

## 6. Typy dokumentów i ikony
1. W Finderze zaznacz `test.7z`, `inner.zip`, plik `.tar`, `.7z.001`, `.z01`. **Get Info › Open with**.
2. ✅ 7-Zip jest na liście; każdy format ma własną grafitową ikonę z etykietą (7Z, ZIP, 001, Z01…), gdy 7-Zip jest domyślną aplikacją.

## 7. RAR (Full / Lite)
1. Najpierw `Tools/fetch_7zz.sh`, potem przebuduj Full (bez tego Full działa jak Lite i ostrzega).
2. ✅ Full otwiera `.rar`, `.part1.rar`, `.r00`. ✅ Lite nie deklaruje RAR (brak go w Open with).

## 8. Uprawnienia, pierwsze uruchomienie, język
1. `defaults delete com.marekkijo.sevenzipmanager OnboardingShown`, uruchom aplikację.
2. ✅ Okno powitalne: rozszerzenie Findera, „Set as Default…”, prywatność (bez Full Disk Access i powiadomień).
3. ✅ Nazwy paneli (np. „Ustawienia systemowe › Ogólne › Rzeczy i rozszerzenia otwierane podczas logowania”) są w języku macOS, niezależnie od języka aplikacji (polskie nazwy sprawdzone z tabelami lokalizacji macOS 27.2).
4. Settings › General › Language: **Polski** → potwierdź restart. ✅ Interfejs po polsku. Wróć na **System default**.

## 9. Extract to „nazwa/”
1. Settings › Extraction: włącz nowy folder zamiast łączenia. Dwa razy Finder › 7-Zip › **Extract to "test/"**.
2. ✅ Powstaje `test` i `test 2`. Wyłączone (domyślnie): zawartość trafia do `test`. **Extract Here** bez zmian.

## 10. Usuwanie po kompresji
1. Add to Archive z **Delete files after compression**. ✅ Domyślnie pliki idą do Kosza bez pytania.
2. Settings › Advanced: **Delete permanently** + „Warn before deleting”. ✅ Ostrzeżenie przed startem kompresji; „Don't ask again” wyłącza ostrzeżenie.

## 11. Menu Findera
1. ✅ Jedna pozycja **7-Zip** w menu kontekstowym (bez duplikatów po starych kopiach).
2. ✅ Ikona „7z” jest monochromatyczna i dopasowuje się do jasnego/ciemnego motywu.
