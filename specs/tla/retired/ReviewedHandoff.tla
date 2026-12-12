---- MODULE ReviewedHandoff ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor pc: model-only — continuation state from preview through host response
\* anchor changes: model-only — changes to observed session or rendered context before agent comparison
\* anchor Change: model-only — changes to observed session or rendered context before agent comparison
\* anchor Preview: port/extensions/studio/agents.js:69-83@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Preview: port/tools/studio-host.patch:202-207@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor accepted: port/extensions/studio/agents.js:85-92@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Confirm: port/extensions/studio/agents.js:85-92@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Resolve: port/tools/studio-host.patch:123-128@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Write: port/tools/studio-host.patch:209-227@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor written: port/tools/studio-host.patch:209-227@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Launch: port/tools/studio-host.patch:173-182@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor started: port/tools/studio-host.patch:173-182@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Done: model-only — review cancelled, rejected, or target started
EXTENDS Naturals, FiniteSets
CONSTANT N
VARIABLES pc, changes, accepted, written, started
vars == <<pc, changes, accepted, written, started>>
Fields == {"identity", "source", "text"}
Init == /\ pc = "preview" /\ changes = {}
        /\ accepted = FALSE /\ written = FALSE /\ started = FALSE
Preview == /\ pc = "preview" /\ pc' = "confirm"
           /\ UNCHANGED <<accepted, changes, written, started>>
Change(f) == /\ pc \in {"confirm","resolve","agent"} /\ Cardinality(changes) < N
             /\ f \notin changes /\ changes' = changes \cup {f}
             /\ UNCHANGED <<pc, accepted, written, started>>
Confirm == /\ pc = "confirm" /\ accepted' \in BOOLEAN
           /\ pc' = IF accepted' THEN "resolve" ELSE "done"
           /\ UNCHANGED <<changes, written, started>>
Resolve == /\ pc = "resolve" /\ pc' = "agent"
           /\ UNCHANGED <<accepted, changes, written, started>>
Write == /\ pc = "agent"
         /\ written' = (changes = {})
         /\ pc' = IF written' THEN "reply" ELSE "done"
         /\ UNCHANGED <<accepted, changes, started>>
Launch == /\ pc = "reply" /\ pc' = "done" /\ started' = written
          /\ UNCHANGED <<accepted, changes, written>>
Done == /\ pc = "done" /\ UNCHANGED vars
Next == \/ Preview \/ Confirm \/ Resolve \/ Write \/ Launch \/ Done
        \/ \E f \in Fields : Change(f)
OnlyReviewed == ((written \/ started) => (accepted /\ changes = {})) /\ (started => written)
====
