# Verificarea comenzilor de redare

Testul folosește pagina generată din clasele Kotlin ale aplicației. Playwright interceptează cererile HTTP și furnizează răspunsuri locale de test, inclusiv operațiile de control TikTok și YouTube. Nu necesită acces la conturi. Verifică pauza, sunetul, derularea, repetarea TikTok și existența unui spațiu separat pentru comenzi. Nu testează politicile platformelor sau decodarea pe un dispozitiv Android.

Pentru Linux cu Java 17+, Node.js, modulul Playwright și Chromium în `/usr/bin/chromium`, setează `APP_CLASSES` la directorul claselor Kotlin compilate ale variantei Android și `KOTLIN_STDLIB` la JAR-ul kotlin-stdlib. Din rădăcina proiectului rulează

```bash
work=$(mktemp -d)
javac -cp "$APP_CLASSES:$KOTLIN_STDLIB" -d "$work" tool/player/Example.java
java -cp "$work:$APP_CLASSES:$KOTLIN_STDLIB" Example "$work"
node tool/player/player.cjs "$work"
flutter test tool/preview_chat_video_test.dart tool/preview_webrtc_test.dart
```

Imaginile sunt salvate în `docs/`. Peisajele din `tool/fixtures/` sunt ilustrații locale pentru teste.
