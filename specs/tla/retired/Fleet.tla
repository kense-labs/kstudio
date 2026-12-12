---- MODULE Fleet ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor host: port/extensions/studio/fleet.js:24-32@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor connected: port/extensions/studio/fleet.js:24-32@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Refresh: port/extensions/studio/fleet.js:24-32@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor row: port/extensions/studio/fleet.js:48-53@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Disconnect: port/extensions/studio/fleet.js:48-53@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor pending: port/extensions/studio/fleet.js:58-63@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Reply: port/extensions/studio/fleet.js:62-65@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor visible: port/extensions/studio/fleet.js:31-32@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor visible: port/extensions/studio/fleet.js:63@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor revoked: model-only — tracks explicit disconnect without further consent
\* anchor Done: model-only — all inventory replies and session reads completed
EXTENDS Naturals
CONSTANT N
VARIABLES host, connected, row, pending, visible, revoked
vars == <<host, connected, row, pending, visible, revoked>>

\* One stable id. Host 1 has consent and an outstanding read.
\* Row numbers identify objects, not machine ids. A replaced row is detached.
Init == /\ host = 1 /\ connected = TRUE /\ row = 1
        /\ pending = {1} /\ visible = FALSE /\ revoked = FALSE

\* Refresh accepts only the latest generation. No await between mapping a
\* single row and starting its authorized session fetch. Each reply can
\* refer to either the old or a new target for the same machine id.
Refresh(h) ==
    /\ row <= N
    /\ host' = h
    /\ connected' = (connected /\ host = h)
    /\ row' = row + 1
    /\ visible' = FALSE
    /\ pending' = IF connected' THEN pending \cup {row'} ELSE pending
    /\ UNCHANGED revoked

Disconnect ==
    /\ ~revoked
    /\ revoked' = TRUE /\ connected' = FALSE /\ visible' = FALSE
    /\ row' = row + 1
    /\ UNCHANGED <<pending, host>>

Reply(r) ==
    /\ r \in pending
    /\ pending' = pending \ {r}
    /\ visible' = IF r = row THEN TRUE ELSE visible
    /\ UNCHANGED <<host, connected, row, revoked>>

Done == /\ row > N /\ pending = {} /\ revoked
        /\ UNCHANGED vars
Next == \/ \E h \in 1..N : Refresh(h)
        \/ Disconnect
        \/ \E r \in 1..(N + 2) : Reply(r)
        \/ Done

NoResurrection == revoked => (~connected /\ ~visible)
HostBound == host # 1 => (~connected /\ ~visible)
====
