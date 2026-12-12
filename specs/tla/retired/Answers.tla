---- MODULE Answers ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor pc: model-only — each confirmation captured revision zero and the same question
\* anchor locked: port/extensions/studio/agents.js:32-42@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Acquire: port/extensions/studio/agents.js:32-42@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor revision: port/extensions/studio/sync.js:58-66@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor revision: port/extensions/studio/sync.js:76-82@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Notify: port/extensions/studio/sync.js:58-66@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Notify: port/extensions/studio/sync.js:76-82@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Verify: port/extensions/studio/sync.js:69-75@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Session: port/extensions/studio/extension.js:261-264@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Question: port/extensions/studio/client.js:137-141@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor sends: port/extensions/studio/client.js:142@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Send: port/extensions/studio/client.js:142@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Release: port/extensions/studio/agents.js:43-44@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Done: model-only — all confirmations have completed or been rejected
\* anchor Reserve: port/extensions/studio/sync.js:76-79@cd5461a909e891ba118974eafe9589509f92f5e8
EXTENDS Naturals
CONSTANT N
Windows == 1..N
VARIABLES pc, locked, revision, sends
vars == <<pc, locked, revision, sends>>

\* Every participant already confirmed an option for the same session
\* and initial revision. The terminal can keep showing the same question.
Init == /\ pc = [w \in Windows |-> "ready"]
        /\ locked = 0 /\ revision = 0 /\ sends = 0
Acquire(w) ==
    /\ pc[w] = "ready"
    /\ locked' = IF locked = 0 THEN w ELSE locked
    /\ pc' = [pc EXCEPT ![w] = IF locked = 0 THEN "verify" ELSE "done"]
    /\ UNCHANGED <<revision, sends>>
Verify(w) ==
    /\ pc[w] = "verify"
    /\ pc' = [pc EXCEPT ![w] = IF revision = 0 THEN "reserve" ELSE "release"]
    /\ UNCHANGED <<locked, revision, sends>>
\* Rename of the new token succeeds before dispatch or aborts the action.
Reserve(w) ==
    /\ pc[w] = "reserve"
    /\ revision' \in {revision, w}
    /\ pc' = [pc EXCEPT ![w] = IF revision' = w THEN "session" ELSE "release"]
    /\ UNCHANGED <<locked, sends>>
Session(w) ==
    /\ pc[w] = "session"
    /\ \E next \in {"question", "release"} : pc' = [pc EXCEPT ![w] = next]
    /\ UNCHANGED <<locked, revision, sends>>
Question(w) ==
    /\ pc[w] = "question"
    /\ \E next \in {"send", "release"} : pc' = [pc EXCEPT ![w] = next]
    /\ UNCHANGED <<locked, revision, sends>>
Send(w) ==
    /\ pc[w] = "send" /\ sends' = sends + 1
    /\ \E next \in {"notify", "release"} : pc' = [pc EXCEPT ![w] = next]
    /\ UNCHANGED <<locked, revision>>
\* Failed temporary write or rename leaves the token unchanged.
Notify(w) ==
    /\ pc[w] = "notify"
    /\ revision' \in {revision, w}
    /\ pc' = [pc EXCEPT ![w] = "release"]
    /\ UNCHANGED <<locked, sends>>
Release(w) ==
    /\ pc[w] = "release" /\ locked = w /\ locked' = 0
    /\ pc' = [pc EXCEPT ![w] = "done"]
    /\ UNCHANGED <<revision, sends>>
Done == /\ \A w \in Windows : pc[w] = "done"
        /\ UNCHANGED vars
Next == \/ \E w \in Windows : Acquire(w) \/ Verify(w) \/ Reserve(w) \/ Session(w) \/ Question(w)
                                \/ Send(w) \/ Notify(w) \/ Release(w)
        \/ Done
SingleAnswer == sends <= 1
====
