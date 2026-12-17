# Messenger 0.66.75 · Fișiere offline prin SimpleX XFTP

## Traseul fișierului

[Integrarea cu motorul SimpleX](lib/simplex/xftp.dart) folosește mesajele native cu atașament XFTP pe o conexiune deja asociată prin SMP. [Messenger](lib/core/messenger_xftp.dart) folosește un nume aleatoriu pentru transfer. Numele afișat, dimensiunea și cheia sunt în mesajul criptat pentru contact. Aplicația verifică identitatea, conversația, identificatorii locali ai transferului, numele opac, protocolul și dimensiunea. Descărcarea necesită o acțiune a destinatarului. Clientul nu aprobă automat relee necunoscute.

[Codul Android](android/app/src/main/java/io/github/nahida4479/ripplo/bridge/XftpFile.kt) folosește AES-256-GCM pentru copia privată a fișierului, cu o cheie aleatorie nouă la fiecare criptare. Blocurile de 256 KiB sunt autentificate individual. Lungimea originală și indexul blocului determină nonce-ul pentru cheia respectivă. Limita locală de 999 900 000 de octeți lasă loc etichetelor de autentificare sub plafonul de un miliard de octeți. XFTP aplică și criptarea proprie de transport. Datele nu trec integral prin memoria Flutter.

## Probe efectuate

- **255 de teste JVM** au trecut. [Testele XFTP](android/app/src/test/java/io/github/nahida4479/ripplo/bridge/XftpFileTest.kt) verifică fișiere mici, blocuri incomplete, trunchiere, date suplimentare, corupere, reordonarea blocurilor, limite și căile de acces.
- [Testul de integrare](test/simplex_test.dart) a folosit biblioteca nativă SimpleX pentru Linux și servere de test SMP și XFTP locale. Am oprit motorul destinatarului înainte de încărcare. După ce expeditorul a primit confirmarea încărcării, l-am oprit și am pornit destinatarul. Descărcarea a început la cerere. Am repornit expeditorul și am verificat confirmarea livrării, absența duplicatelor și ștergerea copiei locale la eliminarea mesajului.
- Am verificat un transfer cu date de test prin interfața simulată a telefonului și încă unul cu un fișier de **8 389 579 de octeți**, criptat și decriptat prin [adaptorul JVM](tool/simplex/XftpLoopback.java) folosind codul Kotlin al aplicației. Conținutul rezultat a fost comparat octet cu octet. Aceste rulări suplimentare nu sunt incluse în totalul Flutter.
- Codul de selecție și export Android și transportul local între vecini au fost simulate în testul pe Linux. Releele publice, telefoanele reale, repausul prelungit și fișierele apropiate de limita XFTP rămân de verificat. Serviciul de test local nu este inclus în APK și utilizatorul nu trebuie să găzduiască un server.
- Am recompilat codul Flutter și Android al aplicației și am reutilizat bibliotecile terțe din 0.66.74. Am verificat că motorul ARM64 conține comenzile folosite de XFTP și că pachetul conține metodele de criptare, verificare și export. Aceste verificări nu constituie o certificare criptografică independentă.

## Verificări

Analiza statică Dart a trecut. Au trecut **1047 teste Flutter**. Am verificat semnătura APK-ului, structura ARM64 și alinierea bibliotecilor, precum și identitatea pachetului Android față de 0.66.74. Versiunea folosește aceeași cheie de test, fără permisiuni suplimentare. Nu am instalat APK-ul pe dispozitive fizice. Pentru utilizarea zilnică recomand o copie de siguranță criptată înainte de instalare.

APK SHA-256 `3616b82a0c6c13cbb793d0ba0c80ff19df01cc19dfc73438a66bae1fa181a35e`

[Instalare și utilizare](VERSIUNE-0.66.75.md)
