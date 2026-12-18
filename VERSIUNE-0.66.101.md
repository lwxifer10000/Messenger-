# Messenger 0.66.101 · Android ARM64

Actualizare pentru eroarea NoSuchMethodError din SignalCore.sessionProtected, apărută la verificarea sesiunii după acceptarea unei invitații. Codul versiunii este 6701.

Aplicația apelează SessionRecord.hasSenderChain() din libsignal. Biblioteca obține intern ora curentă și efectuează aceeași verificare. Astfel, apelul dintre module nu transmite un Instant incompatibil cu tipul disponibil pe Android. Verificarea identității, versiunea sesiunii și indicatorul Triple Ratchet rămân active.

Testul tool/native/check_dex.py compară acum semnătura cerută de aplicație cu metodele disponibile efectiv în APK. Verificarea a detectat problema în 0.66.100 și a trecut pe 0.66.101.

Instalați actualizarea direct peste aplicația existentă. Pe telefonul care trimite invitația, deschideți Caută persoane, invitați un profil nou și păstrați radarul deschis până la acceptare. Verificați apoi conversația, trimiteți un mesaj în fiecare sens și redeschideți aplicația. Testul pe două telefoane fizice rămâne de efectuat.

Această versiune vizează eroarea de compatibilitate Signal. Problemele de livrare și de afișare din auditul suplimentar rămân deschise.
