---- MODULE PanelActions ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor pc: model-only — one click from a rendered panel through the session dispatcher
\* anchor Done: model-only — one click from a rendered panel through the session dispatcher
\* anchor invalid: model-only — observed changes between render and click
\* anchor Change: model-only — observed changes between render and click
\* anchor replaced: port/extensions/studio/fleet.js:24-34@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor replaced: port/extensions/studio/fleet.js:46-59@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Replace: port/extensions/studio/fleet.js:24-34@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Replace: port/extensions/studio/fleet.js:46-59@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Click: port/extensions/studio/panels.js:95-103@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Click: port/extensions/studio/task-sidebar.js:36-44@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Click: port/extensions/studio/panels.js:329-331@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor invoked: port/extensions/studio/panels.js:95-103@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor invoked: port/extensions/studio/panels.js:329-331@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Select: port/extensions/studio/panels.js:139-154@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Select: port/extensions/studio/panel-state.js:61-63@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Resolve: port/extensions/studio/extension.js:229-236@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Resolve: port/extensions/studio/extension.js:254-260@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor acted: port/extensions/studio/extension.js:229-236@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor acted: port/extensions/studio/extension.js:254-260@cd5461a909e891ba118974eafe9589509f92f5e8
EXTENDS Naturals, FiniteSets
CONSTANT N
VARIABLES pc, invalid, replaced, invoked, acted
vars == <<pc, invalid, replaced, invoked, acted>>
Fields == {"hidden","authority","project","revision","document"}
Targets == {"disconnected","machine","session"}
Init == /\ pc = "row" /\ invalid = {} /\ replaced = {}
        /\ invoked = FALSE /\ acted = FALSE
Change(f) == /\ pc = "row" /\ Cardinality(invalid) < N /\ f \notin invalid
             /\ invalid' = invalid \cup {f} /\ UNCHANGED <<pc,replaced,invoked,acted>>
Replace(t) == /\ pc \in {"row","loading"} /\ Cardinality(replaced) < N /\ t \notin replaced
              /\ replaced' = replaced \cup {t} /\ UNCHANGED <<pc,invalid,invoked,acted>>
Click == /\ pc = "row" /\ invoked' = (invalid = {})
         /\ pc' = IF invoked' THEN "select" ELSE "done"
         /\ UNCHANGED <<invalid,replaced,acted>>
Select == /\ pc = "select" /\ pc' = IF replaced = {} THEN "loading" ELSE "done"
          /\ UNCHANGED <<invalid,replaced,invoked,acted>>
Resolve == /\ pc = "loading" /\ acted' = (replaced = {}) /\ pc' = "done"
           /\ UNCHANGED <<invalid,replaced,invoked>>
Done == /\ pc = "done" /\ UNCHANGED vars
Next == \/ Click \/ Select \/ Resolve \/ Done
        \/ \E f \in Fields : Change(f)
        \/ \E t \in Targets : Replace(t)
CurrentEntry == invoked => invalid = {}
SameSessionTarget == acted => (invoked /\ replaced = {})
====
