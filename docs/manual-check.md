# Ręczne sprawdzenie poprawek (commity 72992b5, a900467)

Aplikacja: `build/rel/Build/Products/Release/7-Zip Manager.app`.
Przed startem zamknij starą kopię aplikacji. Jeśli Dock pokazuje starą ikonę, uruchom `killall Dock`.

Do testów przygotuj w Terminalu:

```bash
mkdir -p ~/Desktop/7zm-test/src/folder && cd ~/Desktop/7zm-test
echo "hello" > src/a.txt; echo "world" > src/folder/b.txt; cp /System/Library/Desktop\ Pictures/*.heic src/ 2>/dev/null | head -1
7zz a test.7z ./src/*
```

## 1. Jedno „Open Recent” w menu File
1. Otwórz `test.7z` w aplikacji, potem zamknij okno.
2. Kliknij menu **File**.
3. ✅ Jest dokładnie jedna pozycja **Open Recent**, a w niej `test.7z` i **Clear Menu**.

## 2. Okno „Confirm File Replace”: data i rozmiar
1. Otwórz `test.7z`, zaznacz `a.txt`, **Extract…** (⌘E) do `~/Desktop/7zm-test/out`.
2. Powtórz to samo jeszcze raz.
3. ✅ Pojawia się „Confirm File Replace”. Rozmiar wygląda np. „6 bytes”, a data jak w systemie, np. „3 Dec 2026 at 01:29”, w Twoim czasie lokalnym (bez „+0000”).
4. Powtórz z wnętrza folderu: wejdź do `folder`, zaznacz `b.txt`, wypakuj dwa razy do tego samego miejsca. ✅ To samo formatowanie.

## 3. Okno sum kontrolnych (tabela)
1. W Finderze kliknij prawym na `src/a.txt` i `src/folder/b.txt` → 7-Zip → **CRC SHA → SHA-256**.
2. ✅ Okno z tabelą: kolumny **Name | SHA256 | Size**, hash w jednej linii, czcionka o stałej szerokości.
3. Zaznacz wiersz, ⌘C, wklej w TextEdit. ✅ Wkleja się sam hash.
4. Prawy klik na wierszu → **Copy Line**. ✅ Hash i nazwa pliku.
5. Zrób to samo z **CRC SHA → \*** (wszystkie). ✅ Jest kolumna **Method**, jeden wiersz na każdą metodę.
6. ✅ Okno da się rozciągnąć.

## 4. Quick Look
1. Otwórz `test.7z`, zaznacz `a.txt` (albo obrazek), naciśnij **Spację**.
2. ✅ Podgląd pokazuje plik (nie „No items selected”) i wyrasta z wiersza, nie pojawia się w rogu ekranu.
3. Spacja jeszcze raz zamyka podgląd. Powtórz kilka razy i z menu **Archive → Quick Look** (⌘Y).

## 5. Packed Size dla folderów
1. Otwórz `test.7z`.
2. ✅ Wiersz `folder` ma pustą kolumnę **Packed Size** (nie „0”).

## 6. Liczba pojedyncza/mnoga przy usuwaniu
1. W `test.7z` zaznacz jeden plik → **Delete…** (⌘⌫).
2. ✅ „It will be removed from the archive…”. Anuluj.
3. Zaznacz dwa pliki → Delete. ✅ „They will be removed…”. Anuluj.
4. ✅ Pasek stanu: „1 object selected” / „2 objects selected”.

## 7. Brak zawieszeń
1. Otwórz `test.7z`, otwórz okno sum kontrolnych (punkt 3) i zostaw obie rzeczy otwarte na ~5 minut.
2. ✅ Aplikacja reaguje od razu (menu, przewijanie, przełączanie okien), kursor nie zmienia się w kolorowe kółko.

## 8. Ikona
1. ✅ Dock, Finder (Programy / folder build) i okno „About” pokazują grafitową ikonę.
2. Finder: prawy klik na pliku → menu 7-Zip ma małą grafitową ikonę.
3. **Settings** (⌘,) → **Appearance → App icon**: wybierz **Dark**, potem **Light**. ✅ Ikona w Docku zmienia się od razu.
4. Zamknij i uruchom aplikację ponownie. ✅ Zostaje wybrana ikona.
5. Wróć do **Graphite**. ✅ Finder cały czas pokazuje grafitową (tak ma być).
