# Validarea transporturilor pe Android ARM64

Ramurile `build/messenger-smp-*` produc candidați experimentali nesemnați. Compilarea obișnuită păstrează MQTT. Nu distribui un candidat de laborator ca actualizare stabilă.

- În varianta experimentală, suportul SMP dezactivează releele MQTT pentru toți utilizatorii. Este nevoie de acordul din profilul contactului și de o asociere SMP pe ambele telefoane. Verifică asocierea inițială în proximitate. O identitate verificată nu dovedește existența unei cozi SMP.
- În laboratorul Iroh, textul individual poate trece prin QUIC după acordul ambilor participanți. Asocierea folosește un canal SimpleX deja activ, între contacte verificate. Se folosesc adrese IP directe, fără relee Iroh. NAT-ul sau rețeaua pot împiedica stabilirea sesiunii. Mesajele transmise prin SMP pot ajunge mai târziu dacă destinatarul revine înainte de expirarea cozii. Expeditorul trebuie să fi primit acceptarea de la releu.
- Simulările Flutter folosesc cutii poștale în memorie. Nu certifică serviciile publice, livrarea în Doze sau confidențialitatea întregului dispozitiv.

## Verificări înainte de distribuire

1. Pe două telefoane de test verifică actualizarea cu cheia existentă, istoricul, contactele și restaurarea. Nu încărca cheia privată în Actions.
2. Asociază A și B, verifică identitățile și activează SimpleX pentru fiecare contact. Verifică disponibilitatea cozilor. Trimite în ambele sensuri pe Wi-Fi și pe date mobile.
3. Deconectează B. Trimite din A și așteaptă acceptarea de către releu. Oprește A. Reconectează B și verifică primirea unei singure copii. Reconectează A și verifică separat confirmările salvării și citirii. Repetă cu atașament XFTP și verifică fișierul.
4. În Setări → Rețea activează Tor · SimpleX. Verifică oprirea sesiunilor directe și absența conexiunilor directe noi când Tor nu răspunde. Verifică refuzul apelului fără TURN adecvat și modul exclusiv radio. Acest candidat nu include punți Tor.
5. Testează apeluri audio, video și de grup, comutare Wi-Fi ↔ date, ecran blocat, pierderea rețelei și revenirea din Doze. Măsoară timpii și consumul pe dispozitiv. Nu salva adrese, identități sau mesaje în raport.
6. Verifică Bluetooth și LoRa cu echipamente reale. Verifică dezactivarea fiecărei rute, schimbarea identității și ștergerea unui contact în timpul transmiterii.

## Sesiunea Iroh experimentală

1. Folosește două profiluri de test cu identități verificate și SimpleX funcțional. Verifică întâi că mesajele obișnuite ajung prin SMP.
2. În profilul contactului, apasă „Pornește Iroh” pe un singur telefon. Celălalt telefon nu trebuie să pornească automat Iroh. Invitația conține adrese IP și poate rămâne criptată în coada SMP. Este valabilă 60 de secunde.
3. Pornește și de pe al doilea telefon în intervalul de 60 de secunde. Pe aceeași rețea locală, verifică indicatorul de conectare, trimiterea și confirmarea salvării. Verifică absența duplicatelor când se pierde o confirmare.
4. Oprește sesiunea sau schimbă rețeaua. Verifică dispariția indicatorului și livrarea următorului mesaj prin SMP. Repetă după expirarea sesiunii de 10 minute. Verifică profilul maxim și modul exclusiv radio, în care Iroh trebuie să fie indisponibil.
5. Nu publica APK-ul de laborator. Verifică inițializarea JNI pentru Signal și Iroh pe Android ARM64. Ambele depind de clasele rustls-platform-verifier-android 0.2.0 incluse în libsignal-android 0.108.5. La schimbarea versiunilor verifică din nou compatibilitatea.

Testul Linux utilizează biblioteca QUIC nativă, două instanțe locale, o cutie poștală simulată și un substitut pentru Signal. Nu probează comportamentul Android în fundal.

## APK experimental 0.66.182 test 1

Identificatorul Android este `org.meshchat.messenger.iroh.dev`. Instalarea este separată de versiunea stabilă și de alte distribuții de dezvoltare. Cheia temporară este creată în runner și distrusă după semnare. O viitoare semnătură diferită impune o instalare separată sau dezinstalarea versiunii de test. Folosește date de test.

- Compresia bibliotecilor native reduce descărcarea, iar Android extrage aceste biblioteci la instalare. Spațiul total ocupat după instalare poate crește.
- Numai rezultatul ARM64 care corespunde digestului înregistrat și cheii de cache poate evita recompilarea Rust. O schimbare a bibliotecii impune verificarea noului digest. Nu reutiliza automat o sumă primită din cache.
- Pentru apeluri între clienți compatibili, prima descriere WebRTC este transmisă după obținerea unei adrese utile, urmată la nevoie de completări pentru aceeași sesiune. Testează și o versiune fără această opțiune.
- Verificările de siguranță ale căsuței pot trece la 16 secunde după opt cicluri liniștite în fundal. Activitatea nativă declanșează sincronizarea. Confirmările, apelurile și transferurile active păstrează programarea normală.
- Verificările automate includ SimpleX nativ Linux, servere SMP și XFTP exclusiv pe loopback, recuperarea confirmărilor și o sesiune QUIC între două instanțe. Dispozitivele, schimbarea rețelei și integrarea Signal din aceste teste sunt simulate. Nu reprezintă un audit al securității sau al funcționării pe telefon.
