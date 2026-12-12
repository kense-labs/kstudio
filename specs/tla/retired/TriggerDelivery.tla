---- MODULE TriggerDelivery ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor latest: port/extensions/studio/automation.js:63-66@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor latest: port/extensions/studio/automation.js:80-90@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor offered: port/extensions/studio/automation.js:136-151@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor claims: port/extensions/studio/automation.js:92-100@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor starts: port/extensions/studio/automation.js:102-105@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor faulty: model-only — detect invalid deliveries and lost acknowledgements
\* anchor Observe: port/extensions/studio/automation.js:80-90@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Observe: port/extensions/studio/automation.js:139-146@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Claim: port/extensions/studio/automation.js:92-105@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Idle: model-only — between polls
EXTENDS Naturals, FiniteSets
CONSTANT N
VARIABLES latest, offered, claims, starts, faulty
vars == <<latest,offered,claims,starts,faulty>>
Windows == 1..2
Init == /\ latest = [w \in Windows |-> 0] /\ offered = [w \in Windows |-> 0]
        /\ claims = {} /\ starts = {} /\ faulty = {}
Observe(w,event,now,timer) ==
    /\ offered[w] = 0 /\ event <= now
    /\ LET bad == latest[w] = 0 \/ event <= latest[w] \/ (timer /\ event < now)
           accept == latest[w] > 0 /\ event > latest[w] /\ (~timer \/ event = now)
       IN /\ offered' = [offered EXCEPT ![w] = IF accept THEN event ELSE 0]
          /\ faulty' = IF accept /\ bad THEN faulty \cup {"old"} ELSE faulty
    /\ latest' = [latest EXCEPT ![w] = IF timer THEN now ELSE IF event > @ THEN event ELSE @]
    /\ UNCHANGED <<claims,starts>>
Claim(w,receipt) ==
    /\ offered[w] > 0
    /\ LET e == offered[w]
           acquired == e \notin claims
           launch == acquired /\ receipt
       IN /\ claims' = claims \cup {e}
          /\ starts' = IF launch THEN starts \cup {<<w,e>>} ELSE starts
          /\ faulty' = IF launch /\ (e \in claims \/ ~receipt) THEN faulty \cup {"replay"} ELSE faulty
    /\ offered' = [offered EXCEPT ![w] = 0]
    /\ UNCHANGED latest
Idle == UNCHANGED vars
Next == \/ Idle
        \/ \E w \in Windows, e \in 1..N, n \in 1..N, t \in BOOLEAN : Observe(w,e,n,t)
        \/ \E w \in Windows, ok \in BOOLEAN : Claim(w,ok)
FreshTrigger == "old" \notin faulty
SingleClaim == "replay" \notin faulty /\ \A e \in claims : Cardinality({x \in starts : x[2] = e}) <= 1
====
