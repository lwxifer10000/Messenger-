# Validarea transporturilor pe Android ARM64

Ramurile `build/messenger-smp-*` produc candidați experimentali nesemnați. Compilarea obișnuită păstrează MQTT. Nu distribui un candidat de laborator ca actualizare stabilă.

- În varianta experimentală, suportul SMP dezactivează releele MQTT pentru toți utilizatorii. Este nevoie de acordul din profilul contactului și de o asociere SMP pe ambele telefoane. Verifică asocierea inițială în proximitate. O identitate verificată nu dovedește existența unei cozi SMP.
- Iroh rulează separat în fluxul Iroh local transport check. Înainte de activarea pe Android trebuie verificate biblioteca nativă, asocierea autentificată, schimbarea adreselor și permisiunea de a folosi relee.
- Simulările Flutter folosesc cutii poștale în memorie. Nu certifică serviciile publice, livrarea în Doze sau confidențialitatea întregului dispozitiv.

## Verificări înainte de distribuire

1. Pe două telefoane de test verifică actualizarea cu cheia existentă, istoricul, contactele și restaurarea. Nu încărca cheia privată în Actions.
2. Asociază A și B, verifică identitățile și activează SimpleX pentru fiecare contact. Verifică disponibilitatea cozilor. Trimite în ambele sensuri pe Wi-Fi și pe date mobile.
3. Deconectează B. Trimite din A și așteaptă acceptarea de către releu. Oprește A. Reconectează B și verifică primirea unei singure copii. Reconectează A și verifică separat confirmările salvării și citirii. Repetă cu atașament XFTP și verifică fișierul.
4. În Setări → Rețea activează Tor · SimpleX. Verifică oprirea sesiunilor directe și absența conexiunilor directe noi când Tor nu răspunde. Verifică refuzul apelului fără TURN adecvat și modul exclusiv radio. Acest candidat nu include punți Tor.
5. Testează apeluri audio, video și de grup, comutare Wi-Fi ↔ date, ecran blocat, pierderea rețelei și revenirea din Doze. Măsoară timpii și consumul pe dispozitiv. Nu salva adrese, identități sau mesaje în raport.
6. Verifică Bluetooth și LoRa cu echipamente reale. Verifică dezactivarea fiecărei rute, schimbarea identității și ștergerea unui contact în timpul transmiterii.
