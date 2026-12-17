# Transfer local de 2 GB

Testul generează o secvență H.264 sintetică de 1280 × 720, o repetă într-un MP4 fragmentat și completează ultimii octeți cu o casetă MP4 `free`. Dimensiunea finală este exact 2 000 000 000 de octeți. FFmpeg și ffprobe lucrează prin fluxuri. Pe disc rămâne temporar doar secvența inițială de trei secunde.

Testul folosește verificarea de dimensiune din `DocumentIO` și două instanțe `DirectFile` din Messenger, legate prin cozi în aceeași JVM. Compară numărul de octeți și amprentele SHA-256 la trimitere și la primire. Verifică și respingerea unei selecții cu un octet peste limită. Este un test de integritate. Nu măsoară viteza prin Wi-Fi sau prin rețeaua mobilă.

## Reproducere pe Linux

Ai nevoie de FFmpeg cu libx264, ffprobe, Python 3.8+, Java, compilatorul Kotlin al proiectului și clasele Kotlin compilate ale variantei Android. Setează `APP_CLASSES` la directorul claselor aplicației, iar `KOTLIN_STDLIB` la JAR-ul kotlin-stdlib corespunzător. Folosește căi absolute. Din rădăcina proiectului rulează

```bash
work=$(mktemp -d)
kotlinc -jvm-target 1.8 -Xfriend-paths="$APP_CLASSES" \
  -classpath "$APP_CLASSES:$KOTLIN_STDLIB" -d "$work" tool/gallery/GalleryTransfer.kt
export GALLERY_TEST_CP="$work:$APP_CLASSES:$KOTLIN_STDLIB"
bash tool/gallery/exercise.sh
```

Procesul Java folosește un heap de cel mult 128 MiB. La final, verifică mesajul `Transferred 2000000000 bytes, matching SHA-256` și rezultatul ffprobe pentru H.264 la 1280 × 720. Amprenta clipului poate varia în funcție de versiunea FFmpeg.
