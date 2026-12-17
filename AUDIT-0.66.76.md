# Messenger 0.66.76 · Messenger fără SMS, MMS, agendă sau apeluri prin SIM

## Modificări verificate

- Am eliminat din manifestul final opt permisiuni Android. Acestea sunt `READ_SMS`, `RECEIVE_SMS`, `SEND_SMS`, `WRITE_SMS`, `RECEIVE_MMS`, `RECEIVE_WAP_PUSH`, `READ_CONTACTS` și `READ_PHONE_STATE`. Nu am adăugat permisiuni.
- Au fost scoase receptoarele SMS și MMS, serviciul de răspuns, filtrele pentru mesaje prin operator, alegerea rolului SMS și conexiunea cu agenda și aplicația Telefon. Componentele native ale aplicației au fost recompilate într-un director gol.
- [Controlul manifestului și al APK-ului](tool/check_no_telephony.py) verifică sursa, manifestul rezultat după compilare și identificatori ai vechilor clase și comenzi. Codul pentru actualizare elimină canalele de notificare și preferințele vechi. Verificarea statică identifică indicatori de implementare și are limitele oricărei verificări de acest tip.
- [Testul de migrare](test/retired_routes_test.dart) verifică două reporniri cu profiluri de test. Numerele și setările dispar din contactele active și din înregistrările salvate, iar verificarea și istoricul rămân. O copie externă nu intră în coada de retrimitere.
- [Testele de apel](test/in_app_routes_test.dart) acoperă lipsa conexiunii, revenirea ei, apelurile întrerupte și absența redirecționării către SIM. [Testele meniului](test/composer_panel_test.dart) verifică cele trei opțiuni de atașare în ambele teme și afișarea ca text a numerelor partajate anterior.
- Au trecut **218 teste JVM**. Componentele Flutter și Android ale aplicației au fost recompilate, bibliotecile terțe provin din pachetul 0.66.75. Rămâne de verificat pe un telefon real cum gestionează Android tranziția de la un rol SMS acordat anterior. Aplicația nu stabilește automat înlocuitorul pentru acel rol.

## Verificări

Analiza statică Dart a trecut. Au trecut **976 teste Flutter**. Am verificat semnătura APK-ului, structura ARM64 și alinierea bibliotecilor, precum și identitatea pachetului Android față de 0.66.75. Versiunea folosește aceeași cheie de test, fără permisiuni suplimentare. Nu am instalat APK-ul pe dispozitive fizice. Pentru utilizarea zilnică recomand o copie de siguranță criptată înainte de instalare.

APK SHA-256 `429060af6711b4c6af87d19fa66b8ba73d127f52601bd7acfe46ac750f412b1e`

[Instalare și utilizare](VERSIUNE-0.66.76.md)
