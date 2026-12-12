---- MODULE ParallelWave ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor pending: port/extensions/studio/parallel.js:192-197@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor done: port/extensions/studio/parallel.js:100-111@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor failed: port/extensions/studio/parallel.js:143-154@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor usage: port/extensions/studio/parallel.js:113-131@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor expired: port/extensions/studio/parallel.js:132-142@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor broken: model-only — record each refused precondition at dispatch or staging
\* anchor Dispatch: port/extensions/studio/parallel.js:113-139@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Dispatch: port/extensions/studio/parallel.js:192-197@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Stage: port/extensions/studio/parallel.js:82-111@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Stage: port/extensions/studio/parallel.js:174-190@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Fail: port/extensions/studio/parallel.js:143-154@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Expire: port/extensions/studio/parallel.js:132-142@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Idle: model-only — no further work
EXTENDS Naturals, FiniteSets
CONSTANT N
VARIABLES pending, done, failed, usage, expired, broken
vars == <<pending,done,failed,usage,expired,broken>>
Jobs == 1..N
Needs(i) == IF i = N THEN {1} ELSE {}
Init == /\ pending = {} /\ done = {} /\ failed = {}
        /\ usage = 0 /\ expired = FALSE /\ broken = {}
Dispatch(batch,consent,cost) ==
    /\ pending = {} /\ batch # {} /\ Cardinality(batch) <= 2
    /\ batch \cap (done \cup failed) = {}
    /\ LET ordered == \A i \in batch : Needs(i) \subseteq done
           funded == usage + cost <= N /\ ~expired
       IN /\ ordered /\ consent /\ funded
          /\ broken' = IF ordered /\ consent /\ funded THEN broken ELSE broken \cup {"launch"}
    /\ pending' = batch /\ usage' = usage + cost
    /\ UNCHANGED <<done,failed,expired>>
Stage(i,target,origin,approved) ==
    /\ i \in pending /\ ~expired /\ approved
    /\ target = i /\ origin
    /\ broken' = IF target = i /\ origin /\ approved THEN broken ELSE broken \cup {"isolation"}
    /\ done' = done \cup {i} /\ pending' = pending \ {i}
    /\ UNCHANGED <<failed,usage,expired>>
Fail(i) == /\ i \in pending /\ failed' = failed \cup {i} /\ pending' = pending \ {i}
           /\ UNCHANGED <<done,usage,expired,broken>>
Expire == /\ ~expired /\ expired' = TRUE /\ UNCHANGED <<pending,done,failed,usage,broken>>
Idle == /\ pending = {} /\ UNCHANGED vars
Next == \/ Idle \/ Expire
        \/ \E b \in SUBSET Jobs, ok \in BOOLEAN, p \in 1..2 : Dispatch(b,ok,p*Cardinality(b))
        \/ \E i \in Jobs : Fail(i)
        \/ \E i \in Jobs, t \in 0..N, base \in BOOLEAN, ok \in BOOLEAN : Stage(i,t,base,ok)
ReadyWave == "launch" \notin broken /\ usage <= N /\ (N \in (pending \cup done) => 1 \in done)
OwnCheckout == "isolation" \notin broken /\ done \cap failed = {}
====
