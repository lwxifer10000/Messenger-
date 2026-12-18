# Messenger 0.66.78 · Verificări și limite

Versiune de test pentru Android 12+ ARM64, cod 6678. Verificările de mai jos sunt interne. Nu am instalat această versiune pe un dispozitiv fizic.

## Conversații de grup și design

- [Testele de grup](test/messenger_features_test.dart) verifică stabilitatea culorilor la reordonarea participanților, cele 20 de culori distincte și un raport de contrast de cel puțin 4,5 la 1 pe fundalul mesajului și al listei. Acoperă temele deschisă, închisă și AMOLED. Pentru a distinge persoanele, Messenger afișează și numele în clar în conversația deblocată.
- Codul [meniului](lib/ui/components/chat_tools.dart) atribuie o poziție fiecărui membru după sortarea identificatorilor, inclusiv cel propriu. Redenumirea contactului păstrează culoarea. Două nume identice primesc un sufix scurt, care ajută la identificare vizuală și nu înlocuiește verificarea criptografică a contactului.
- Testele acoperă trecerea din meniul grupului la mesajul cu link, notificările, fixarea, mențiunile și restricția de publicare în grupurile de anunțuri. Lista de conținut se construiește din istoricul local disponibil. Selectarea unei intrări duce la mesajul sursă.
- [Șapte capturi în română](tool/preview_controls_test.dart) folosesc componentele aplicației pe date fictive, inclusiv o stare simulată de conectare în profil. Interfața se inspiră din [tipografia Signal Android](https://github.com/signalapp/Signal-Android/blob/a5642218c72b961f98ebc60be5b2255c04f171cb/core/ui/src/main/java/org/signal/core/ui/compose/theme/SignalTheme.kt) și din [organizarea meniurilor Element X Android](https://github.com/element-hq/element-x-android/blob/1b8f262437d761935a3f5e0964de625f7267791e/features/home/impl/src/main/kotlin/io/element/android/features/home/impl/roomlist/RoomListContextMenu.kt). Fontul sans-serif este furnizat local de Android. Aspectul poate varia în funcție de telefon.

## Pornire și stocare

- [Pornirea](lib/main.dart) permite afișarea interfeței de permisiuni în timp ce se pregătește modulul audio și se curăță memoria temporară. [Inițializarea](lib/core/messenger_core.dart) suprapune opt citiri locale independente. Operațiile din Android Keystore pentru cheia bazei de date rulează pe un fir de lucru. Curățarea vechilor fișiere este marcată local după succes și se reia la eșec. Nu am măsurat timpul de pornire pe telefon.
- [NativeStore](android/app/src/main/java/io/github/nahida4479/ripplo/data/NativeStore.kt) verifică existența unei înregistrări prin `SELECT 1`. [Testele de stocare](test/store_test.dart) verifică utilizarea metodei `dbHas` pentru chei prezente și absente, fără citirea întregului atașament. Un test separat cu un adaptor SQLite local a verificat migrarea a 531 de înregistrări, revenirea după întrerupere, citirea în blocuri, indexarea grupurilor, ștergerea, restaurarea cu altă cheie și diferența dintre etichetele de notificare.

## Confidențialitate

- [Blocarea](lib/services/app_lock.dart) păstrează istoricul acoperit în timpul reîncărcării profilului. [Testele](test/services/lock_test.dart) simulează inclusiv un răspuns biometric întârziat. Datele conversațiilor încărcate anterior se golesc la reinițializare.
- [Notificările Android](android/app/src/main/java/io/github/nahida4479/ripplo/platform/Notifier.kt) folosesc etichete HMAC dependente de cheia locală. Activarea blocării ascunde previzualizările noi și încearcă să retragă notificările vizibile care conțin nume ori text. La erori de citire sau la setări invalide, previzualizarea rămâne ascunsă. Mesajele deja observate sau păstrate de istoricul Android pot rămâne accesibile.
- Configurația rețelei rămâne aceeași. Interlocutorii pot afla adresa IP în apeluri directe. Releele și furnizorii de previzualizări externe pot observa metadatele conexiunii.

## Verificarea pachetului

- Analiza statică Dart a trecut. Au trecut **986 teste Flutter** și **223 de teste JVM**. Am actualizat 144 de imagini de referință Flutter și am verificat separat ecranele noi.
- Pachetul păstrează semnătura de test, identificatorul și permisiunile din 0.66.77. Am recompilat codul Flutter ARM64 și codul Android și am reutilizat resursele și dependențele native neschimbate din pachetul precedent. Am verificat manifestul, arhitectura și absența integrării cu telefonia în surse și APK.
- Verificările pe calculator nu măsoară latența apelurilor, consumul sau comportamentul notificărilor pe Pixel. Aceste aspecte necesită teste pe dispozitive fizice.

APK SHA-256 `2336e4b435e28b33eeb4ce4af3378b1cf6e40517d97b333a33d27d9b84b6fae1`

[Instalare și capturi](VERSIUNE-0.66.78.md)
