# Verificări tehnice pentru Messenger 0.66.64

## Probleme urmărite

Pe 0.66.63, după acceptarea invitației, un eșec al canalului inițial WebRTC putea închide apelul înainte ca mecanismul de recuperare al apelurilor active să fie disponibil. Pe Wi-Fi local, prima eroare a serviciului media elimina definitiv controlul video din apel. Aceste comportamente au fost identificate în cod. Captura de ecran singură nu stabilește cauza exactă a erorii pe dispozitivele raportate.

## Modificări

- La apelurile prin internet, două versiuni compatibile pot repeta o singură dată negocierea ICE în etapa de conectare. După acceptare, destinatarul generează oferta nouă. Identificatorul apelului, cheia și consimțământul rămân aceleași. Mesajele întârziate de la conexiunea anterioară sunt ignorate.
- Pe Wi-Fi local, două dispozitive actualizate pornesc serviciul video la cerere. După o eroare, următoarea încercare folosește o sesiune media nouă, păstrând contoarele criptografice ale apelului. Reapariția comenzii nu activează camera.
- Pista video la distanță se poate atașa și după răspunsul SDP. Eșecul setărilor opționale de codec permite continuarea cu valorile WebRTC implicite.
- S-a extins perioada de descoperire ICE pentru STUN și TURN. Adresele vechi fără prefix păstrează TLS. Numai prefixul explicit `turn:` cere UDP și TCP fără TLS. Profilurile exclusive TURN își păstrează restricția.
- Testul de alocare TURN folosește o sesiune distinctă și politica exclusiv prin releu. Nu transmite descrierea altei persoane. Erorile de pornire, descoperire, semnalizare și conectare se afișează separat, fără publicarea datelor de acces.

## Verificări și limite

Analiza statică Dart a trecut. Au trecut 978 de teste Flutter. Acestea includ întreruperea negocierii inițiale după acceptare, mobil–mobil și mobil–Wi-Fi, repornirea motorului video în același apel, răspunsurile întârziate și validarea unui candidat de tip releu. Cele 232 de teste JVM includ verificări pentru URI-urile TLS, UDP și TCP.

Codul Android recompilat în DEX și codul Flutter AOT ARM64 sunt asamblate cu resursele și bibliotecile pachetului de test 0.66.63. Semnătura rămâne cea a versiunii anterioare. Pachetul are codul 6664 și necesită Android 12 sau mai nou.

Testele conexiunilor folosesc simulări și nu constituie măsurători efectuate pe telefoane. Nu există aici o pereche de dispozitive Android cu două cartele SIM sau un cont TURN autorizat. Rămân de verificat pe dispozitive conexiunea prin operator, alocarea printr-un furnizor comercial, camera pe ambele sensuri și stabilitatea efectivă a imaginii. SimpleX rămâne calea pentru mesaje și semnalizarea inițială. Traficul audio-video folosește WebRTC.
