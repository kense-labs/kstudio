---- MODULE TaskInbox ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor state: port/extensions/studio/task-inbox.js:91-125@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor pending: port/extensions/studio/task-inbox.js:100-109@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor groups: port/extensions/studio/task-inbox.js:15-30@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor invalid: port/extensions/studio/task-inbox.js:132-163@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor invalid: port/extensions/studio/task-inbox.js:111-115@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor used: port/extensions/studio/task-inbox.js:33-51@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor errors: model-only — retain observed safety violations
\* anchor Begin: port/extensions/studio/task-inbox.js:149-156@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Invalidate: port/extensions/studio/task-inbox.js:171-180@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Invalidate: port/extensions/studio/task-inbox.js:210-217@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Publish: port/extensions/studio/task-inbox.js:20-30@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Publish: port/extensions/studio/task-inbox.js:151-162@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Click: port/extensions/studio/task-inbox.js:43-50@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Click: port/extensions/studio/task-inbox.js:109-115@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Idle: model-only — no further input
EXTENDS Naturals, FiniteSets
CONSTANT N
VARIABLES state,pending,groups,invalid,used,errors
vars == <<state,pending,groups,invalid,used,errors>>
Reasons == {"project","hidden","disconnect","grant"}
Bad == {"failed","interrupted"}
Init == /\ state="new" /\ pending=FALSE /\ groups={} /\ invalid={} /\ used={} /\ errors={}
Begin(s,p) == /\ state="new" /\ state'=s /\ pending'=p
              /\ UNCHANGED <<groups,invalid,used,errors>>
Invalidate(f) == /\ state#"new" /\ invalid'=invalid \cup {f} /\ groups'={}
                 /\ UNCHANGED <<state,pending,used,errors>>
Publish == /\ state#"new" /\ groups={} /\ invalid={}
           /\ groups'=IF pending \/ state \in Bad THEN {"attention"} ELSE IF state="done" THEN {"done"} ELSE {"running"}
           /\ errors'=IF invalid#{} THEN errors \cup {"late"} ELSE errors
           /\ UNCHANGED <<state,pending,invalid,used>>
Click(i,target) ==
    /\ groups#{} /\ invalid={}
    /\ i \notin used /\ target="original"
    /\ used'=used \cup {i}
    /\ errors'=IF i \in used \/ target#"original" THEN errors \cup {"route"} ELSE errors
    /\ UNCHANGED <<state,pending,groups,invalid>>
Idle == UNCHANGED vars
Next == \/ Idle \/ Publish
        \/ \E s \in {"running","done","failed","interrupted"}, p \in BOOLEAN : Begin(s,p)
        \/ \E f \in Reasons : Invalidate(f)
        \/ \E i \in 1..N, t \in {"original","other","approve","send","rerun"} : Click(i,t)
InboxScope == /\ Cardinality(groups)<=1
              /\ (groups#{} => groups=IF pending \/ state \in Bad THEN {"attention"} ELSE {state})
CurrentInbox == /\ "late" \notin errors /\ (invalid#{} => groups={})
OpenOnce == "route" \notin errors
====
