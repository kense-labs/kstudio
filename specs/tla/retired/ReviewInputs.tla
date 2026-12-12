---- MODULE ReviewInputs ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor origin: port/extensions/studio/evidence.js:142-151@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor tool: port/extensions/studio/evidence.js:152-154@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor result: port/extensions/studio/evidence.js:133-163@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Decide: port/extensions/studio/evidence.js:133-163@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Done: model-only — pure comparison returned
EXTENDS Naturals
CONSTANT N
VARIABLES origin, tool, result
vars == <<origin, tool, result>>
\* 1 = present and equal, 2 = different, 3 = missing on either or both sides.
\* A baseline not belonging to its checkout is treated as missing.
Origins == {"target", "repository", "commit", "patch"}
Tools == {"entry", "build", "platform", "dependencies", "version", "args"}
Init == /\ origin \in [Origins -> 1..N]
        /\ tool \in [Tools -> 1..N]
        /\ result = "pending"
Decide == /\ result = "pending"
          /\ result' = IF (\A f \in Origins : origin[f] = 1)
                          /\ (\A f \in Tools : tool[f] = 1)
                       THEN "comparable" ELSE "refused"
          /\ UNCHANGED <<origin, tool>>
Done == /\ result # "pending" /\ UNCHANGED vars
Next == Decide \/ Done
CommonOrigin == result = "comparable" => origin = [f \in Origins |-> 1]
SameToolchain == result = "comparable" => tool = [f \in Tools |-> 1]
====
