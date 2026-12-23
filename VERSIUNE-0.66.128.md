# Messenger 0.66.128 · candidat local

Android 12+ · ARM64 · 6728 · nepublicat

- După confirmarea stării offline de către motorul SimpleX, Messenger suspendă verificările periodice pe rețele fără internet validat. La validare, aplicația verifică imediat mesajele în așteptare.
- Dacă salvarea unui mesaj din coada Android eșuează repetat, aplicația poate reîncerca o dată după cinci minute de activitate a sistemului, cât timp procesul rămâne disponibil. Mesajul rămâne criptat în coadă până la confirmarea procesării.

## Limite

Reîncercarea folosește timpul de funcționare Android, fără a trezi telefonul. Somnul profund poate prelungi intervalul. Dacă procesul se închide, recuperarea obișnuită din coada persistentă rămâne disponibilă la repornirea aplicației. Nu se modifică formatul datelor sau regulile de confirmare a livrării.

## Verificări locale

- În testul Flutter „audit128 unvalidated handovers” cu 20 de schimbări de rută nevalidată, apelurile suplimentare la changed() au coborât de la 20 la 0 în fundal și de la 37 la 0 în prim-plan. La validare, fiecare caz a confirmat salvarea în baza locală, o notificare și starea livrat la expeditor.
- BLE și L2CAP simulate, cu și fără pierderea ACK de transport, au recuperat 80 de confirmări pentru 80 de expedieri originale. Nu s-au măsurat latența radio sau autonomia pe telefon.
- LeaseRecoveryTest verifică regăsirea exactă a înregistrării după compactare, prioritatea unui consumator care a preluat deja mesajul, limita de o reîncercare și recuperarea după redeschidere.
- Cele două suite Kotlin/JVM au trecut 28 și respectiv 40 de teste. Programarea Android prin Handler și integrarea completă a pluginului rămân de verificat pe Android.
- Flutter analyze fără probleme. Toate cele 125 de teste din delivery_recovery, inbox_recovery, background_ui, radio_power, private_background și call_recovery au trecut.
