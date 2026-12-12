---- MODULE Navigation ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor pc: model-only — stages of one navigation or worktree request
\* anchor Done: model-only — terminal state
\* anchor changes: model-only — observed differences from selected resources
\* anchor Change: model-only — host, checkout, or authorization changes
\* anchor local: port/extensions/studio/navigation.js:81-93@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Group: port/extensions/studio/navigation.js:81-93@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor reuse: port/extensions/studio/navigation.js:98-112@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Focus: port/extensions/studio/navigation.js:98-112@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor approved: port/extensions/studio/launch.js:13-16@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Choose: port/extensions/studio/launch.js:13-16@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Create: port/extensions/studio/launch.js:17-28@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor started: port/extensions/studio/extension.js:210-215@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Dispatch: port/extensions/studio/launch.js:29-38@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Dispatch: port/extensions/studio/extension.js:210-215@cd5461a909e891ba118974eafe9589509f92f5e8
EXTENDS Naturals, FiniteSets
CONSTANT N
VARIABLES pc, changes, local, reuse, approved, started
vars == <<pc, changes, local, reuse, approved, started>>
Route == {"remote","path"}
Identity == {"host","session","created","cwd","closed","executable","agent"}
Invalid == {"source","authorization","target"}
Init == /\ pc = "open" /\ changes = {}
        /\ local = FALSE /\ reuse = FALSE /\ approved = FALSE /\ started = FALSE
Change(f) == /\ pc # "done" /\ Cardinality(changes) < N /\ f \notin changes
             /\ changes' = changes \cup {f} /\ UNCHANGED <<pc,local,reuse,approved,started>>
Group == /\ pc = "open" /\ pc' = "done"
         /\ local' = (changes \cap Route = {}) /\ UNCHANGED <<changes,reuse,approved,started>>
Focus == /\ pc = "open" /\ pc' = "done"
         /\ reuse' = (changes \cap Identity = {}) /\ UNCHANGED <<changes,local,approved,started>>
Choose == /\ pc = "open" /\ approved' \in BOOLEAN
          /\ pc' = IF approved' THEN "confirmed" ELSE "done"
          /\ UNCHANGED <<changes,local,reuse,started>>
Create == /\ pc = "confirmed"
          /\ pc' = IF changes \cap {"source","authorization"} = {} THEN "created" ELSE "done"
          /\ UNCHANGED <<changes,local,reuse,approved,started>>
Dispatch == /\ pc = "created" /\ pc' = "done"
            /\ started' = (changes \cap Invalid = {})
            /\ UNCHANGED <<changes,local,reuse,approved>>
Done == /\ pc = "done" /\ UNCHANGED vars
Next == Group \/ Focus \/ Choose \/ Create \/ Dispatch \/ Done
        \/ \E f \in Route \cup Identity \cup Invalid : Change(f)
LocalOnly == local => changes \cap Route = {}
LiveTerminal == reuse => changes \cap Identity = {}
VerifiedLaunch == started => (approved /\ changes \cap Invalid = {})
====
