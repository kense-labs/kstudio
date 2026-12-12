---- MODULE Chat ----
\* sync: 9a611b0a76b00d3ed1646e7bce504114382cfd13
\* anchor phase: port/extensions/studio/chat.js:7-18@9a611b0a76b00d3ed1646e7bce504114382cfd13
\* anchor turn: port/extensions/studio/chat.js:70-75@9a611b0a76b00d3ed1646e7bce504114382cfd13
\* anchor pending: port/extensions/studio/chat.js:56-67@9a611b0a76b00d3ed1646e7bce504114382cfd13
\* anchor sent: port/extensions/studio/chat.js:70-83@9a611b0a76b00d3ed1646e7bce504114382cfd13
\* anchor answered: port/extensions/studio/chat.js:86-96@9a611b0a76b00d3ed1646e7bce504114382cfd13
\* anchor view: port/extensions/studio/chat-ui.js:164-233@9a611b0a76b00d3ed1646e7bce504114382cfd13
\* anchor violation: model-only — record stale operations at their linearization point
\* anchor Switch: port/extensions/studio/chat-ui.js:164-233@9a611b0a76b00d3ed1646e7bce504114382cfd13
\* anchor Send: port/extensions/studio/chat.js:70-83@9a611b0a76b00d3ed1646e7bce504114382cfd13
\* anchor Send: port/extensions/studio/chat-ui.js:140-147@9a611b0a76b00d3ed1646e7bce504114382cfd13
\* anchor Send: port/extensions/studio/chat-ui.js:234-279@9a611b0a76b00d3ed1646e7bce504114382cfd13
\* anchor Ask: port/extensions/studio/chat.js:62-67@9a611b0a76b00d3ed1646e7bce504114382cfd13
\* anchor Withdraw: port/extensions/studio/chat.js:56-60@9a611b0a76b00d3ed1646e7bce504114382cfd13
\* anchor Reply: port/extensions/studio/chat.js:86-96@9a611b0a76b00d3ed1646e7bce504114382cfd13
\* anchor Settle: port/extensions/studio/chat.js:42-49@9a611b0a76b00d3ed1646e7bce504114382cfd13
\* anchor Close: port/extensions/studio/chat.js:10-23@9a611b0a76b00d3ed1646e7bce504114382cfd13
\* anchor Close: port/extensions/studio/chat-ui.js:290-311@9a611b0a76b00d3ed1646e7bce504114382cfd13
\* anchor Delivery: port/extensions/studio/chat.js:25-28@9a611b0a76b00d3ed1646e7bce504114382cfd13
EXTENDS Naturals, FiniteSets
CONSTANT N
VARIABLES phase, turn, view, pending, sent, answered, violation
vars == <<phase, turn, view, pending, sent, answered, violation>>
Views == {"chat","terminal","split"}
Keys == 1..2
Init == /\ phase = "ready" /\ turn = 0 /\ view = "chat"
        /\ pending = {} /\ sent = {} /\ answered = {} /\ violation = {}
Switch(v) == /\ view' = v /\ UNCHANGED <<phase, turn, pending, sent, answered, violation>>
Send(i) == /\ phase = "ready" /\ turn < N /\ i <= turn+1
           /\ i = turn+1
           /\ sent' = sent \cup {i} /\ phase' = "running" /\ turn' = turn+1
           /\ violation' = IF i \in sent THEN violation \cup {"send"} ELSE violation
           /\ UNCHANGED <<view,pending,answered>>
Ask(k) == /\ phase = "running" /\ k \notin pending /\ <<turn,k>> \notin answered
          /\ pending' = pending \cup {k}
          /\ UNCHANGED <<phase,turn,view,sent,answered,violation>>
Withdraw(k) == /\ k \in pending /\ pending' = pending \ {k}
               /\ answered' = answered \cup {<<turn,k>>}
               /\ UNCHANGED <<phase,turn,view,sent,violation>>
Reply(t,k,same) == /\ phase = "running" /\ t <= turn
                   /\ same /\ t = turn /\ k \in pending
                   /\ pending' = pending \ {k} /\ answered' = answered \cup {<<t,k>>}
                   /\ violation' = IF ~same \/ t # turn \/ k \notin pending \/ <<t,k>> \in answered
                                   THEN violation \cup {"reply"} ELSE violation
                   /\ UNCHANGED <<phase,turn,view,sent>>
Settle == /\ phase = "running" /\ phase' = "ready" /\ pending' = {}
          /\ UNCHANGED <<turn,view,sent,answered,violation>>
Close == /\ phase' = "closed" /\ pending' = {}
         /\ UNCHANGED <<turn,view,sent,answered,violation>>
Delivery == /\ phase = "running"
            /\ violation' = IF phase = "closed" THEN violation \cup {"late"} ELSE violation
            /\ UNCHANGED <<phase,turn,view,pending,sent,answered>>
Next == \/ Settle \/ Close \/ Delivery
        \/ \E v \in Views : Switch(v)
        \/ \E t \in 1..N : Send(t)
        \/ \E k \in Keys : Ask(k) \/ Withdraw(k)
        \/ \E t \in 1..N, k \in Keys, same \in BOOLEAN : Reply(t,k,same)
OneDispatch == "send" \notin violation /\ Cardinality(sent) = turn
ExactApproval == "reply" \notin violation
ClosedStaysClosed == "late" \notin violation /\ (phase = "closed" => pending = {})
====
