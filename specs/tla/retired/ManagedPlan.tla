---- MODULE ManagedPlan ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor pc: model-only — persistent state at invocation boundaries
\* anchor Done: model-only — persistent state at invocation boundaries
\* anchor doneSet: port/extensions/studio/plan.js:111-118@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Finish: port/extensions/studio/plan.js:111-118@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor pending: port/extensions/studio/plan.js:41-75@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Resume: port/extensions/studio/plan.js:41-75@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Dispatch: port/extensions/studio/plan.js:77-99@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor cost: port/extensions/studio/plan.js:34-40@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor cost: port/extensions/studio/plan.js:86-101@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor calls: port/extensions/studio/plan.js:34-40@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor calls: port/extensions/studio/plan.js:86-101@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor elapsed: port/extensions/studio/plan.js:34-40@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor elapsed: port/extensions/studio/plan.js:86-101@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Pause: port/extensions/studio/plan.js:105-115@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Interrupt: model-only — lost result after durable dispatch
\* anchor bad: model-only — record dependency, duplicate and budget errors at dispatch
\* anchor overspent: model-only — record dependency, duplicate and budget errors at dispatch
\* anchor Stop: model-only — refusal, explicit stop or no more tasks
EXTENDS Naturals
CONSTANT N
VARIABLES pc, doneSet, pending, calls, cost, elapsed, bad, overspent
vars == <<pc, doneSet, pending, calls, cost, elapsed, bad, overspent>>
Init == /\ pc = "ready" /\ doneSet = {} /\ pending = 0
        /\ calls = 0 /\ cost = 0 /\ elapsed = 0 /\ bad = FALSE /\ overspent = FALSE
Dependencies(i) == IF i = 1 THEN {} ELSE {1}
Dispatch(i,p) ==
    /\ pc = "ready" /\ pending = 0
    /\ i \notin doneSet /\ Dependencies(i) \subseteq doneSet
    /\ calls < N /\ elapsed < N /\ cost + p <= N
    /\ pc' = "inflight" /\ pending' = i /\ calls' = calls+1 /\ cost' = cost+p
    /\ bad' = (bad \/ i \in doneSet \/ ~(Dependencies(i) \subseteq doneSet) \/ pending # 0)
    /\ overspent' = (overspent \/ calls+1 > N \/ elapsed >= N \/ cost+p > N)
    /\ UNCHANGED <<doneSet, elapsed>>
Finish(t) == /\ pc = "inflight" /\ pc' = "paused"
             /\ doneSet' = doneSet \cup {pending} /\ pending' = 0 /\ elapsed' = elapsed+t
             /\ UNCHANGED <<calls,cost,bad,overspent>>
Pause == /\ pc = "inflight" /\ pc' = "paused" /\ pending' = 0
         /\ elapsed' = elapsed+1
         /\ UNCHANGED <<doneSet,calls,cost,bad,overspent>>
Interrupt == /\ pc = "inflight" /\ pc' = "unknown"
             /\ UNCHANGED <<doneSet,pending,calls,cost,elapsed,bad,overspent>>
Resume == /\ pc \in {"paused","unknown"}
          /\ pc' = IF pending = 0 THEN "ready" ELSE "done"
          /\ UNCHANGED <<doneSet,pending,calls,cost,elapsed,bad,overspent>>
Stop == /\ pc = "ready" /\ pc' = "done"
        /\ UNCHANGED <<doneSet,pending,calls,cost,elapsed,bad,overspent>>
Done == /\ pc = "done" /\ UNCHANGED vars
Next == \/ Pause \/ Interrupt \/ Resume \/ Stop \/ Done
        \/ \E i \in 1..N, p \in 0..N : Dispatch(i,p)
        \/ \E t \in 1..N : Finish(t)
OrderedResume == ~bad /\ (pc = "ready" => pending = 0)
BudgetBound == ~overspent
====
