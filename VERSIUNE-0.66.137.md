# Messenger 0.66.137 · Test

Android 12+ · ARM64 · 6737 · cheie de test

- În apelurile de grup, trimiterea cadrelor audio și video este gestionată separat pentru fiecare participant. Un participant lent nu mai blochează expedierea către ceilalți.
- După o eroare temporară la pornire, serviciul Android poate reîncerca de până la patru ori inițializarea recepției în fundal. Restricțiile Android rămân valabile.
- La reîncercarea salvării în aceeași sesiune, mesajele păstrează ora primei recepții și nu înlocuiesc în listă previzualizarea unui mesaj mai nou.
- Alertele de grup pentru mențiuni verifică numele întreg, inclusiv în fundal.
- Codul QR multipart se oprește când aplicația intră în pauză și reia afișarea la revenire.
- Fundalurile animate din Aspect se opresc când ies din zona vizibilă.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.
