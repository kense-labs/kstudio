#!/usr/bin/env bash
# Argument: path to the dmoka/skills checkout. Run from inside KStudio.
set -euo pipefail
skills=$(cd "${1:?pass the dmoka/skills checkout}" && pwd)
[[ $(git -C "$skills" rev-parse HEAD) == d1006e14b02b3aa8ea2c4e7532eeeb6db1b41ede ]] || {
    echo "Use the dmoka/skills revision in README.md" >&2
    exit 2
}
s="$skills/skills/model-check-design/scripts"
cd "$(dirname "$0")"
base=$(mktemp -d "${TMPDIR:-/tmp}/kstudio-verification.XXXXXXXX")
trap 'rm -r -- "$base"' EXIT
"$s/setup.sh" --check
failed=0
verify() {
    local spec=$1 check=$2 cfg code
    for cfg in "$check.cfg" "${check}Large.cfg"; do
        "$s/freeze.sh" check "$spec.tla" --config "$cfg"
        code=0
        "$s/model-check-design.sh" "$spec.tla" --config "$cfg" > "$base/result" || code=$?
        cat "$base/result"
        case "$code" in
            0)
                while read -r kind action; do
                    if [[ "$kind" == action ]] && ! grep -Eq "^actions .* $action=[1-9]" "$base/result"; then
                        echo "Missing named coverage for $action" >&2
                        exit 5
                    fi
                done < "${cfg%.cfg}.frozen"
                for name in $("$s/tla.pl" actions "$spec.tla"); do
                    grep -Eq "^actions .* $name=[1-9]" "$base/result" || exit 5
                done
                ;;
            1) failed=1 ;;
            *) exit "$code" ;;
        esac
    done
}
mutate() {
    "$s/able-to-fail.sh" "$1.tla" --config "$2.cfg" --line "$3" --from "$4" --to "$5"
}
echo 'Historical models only. These checks make no claim about the current application.'
(
    cd retired
    verify Chat OneDispatch
    verify Chat ExactApproval
    verify Chat ClosedStaysClosed
    mutate Chat OneDispatch 31 'i = turn+1' 'TRUE'
    mutate Chat ExactApproval 42 'same /\ t = turn /\ k \in pending' 'k \in pending'
    mutate Chat ClosedStaysClosed 51 'phase = "running"' 'TRUE'
    verify Answers SingleAnswer
    verify Fleet NoResurrection
    verify Fleet HostBound
    verify HostSave SingleWinner
    verify HostSave RetrySafe
    verify HostSave ExternalSafe
    verify HostK FreshDiagnostics
    verify ReviewInputs CommonOrigin
    verify ReviewInputs SameToolchain
    verify ReviewFresh FreshResults
    verify ReviewAccess AuthorizedOnly
    verify ProjectProof StableInspection
    verify ProjectProof BoundOutput
    verify HistoryAccess LiveSearch
    verify HistoryAccess ScopedText
    verify ReviewedHandoff OnlyReviewed

    verify ManagedWrite ApprovedWrite
    verify ManagedWrite NoClobber
    verify ManagedPlan OrderedResume
    verify ManagedPlan BudgetBound
    verify LabResults CurrentLab
    verify LabResults SameDiagnostic
    verify PageCapture PrivatePreview

    verify PanelReads FreshSummary
    verify PanelActions CurrentEntry
    verify PanelActions SameSessionTarget

    verify Navigation LocalOnly
    verify Navigation LiveTerminal
    verify Navigation VerifiedLaunch


    verify ParallelWave ReadyWave
    verify ParallelWave OwnCheckout
    verify SelectedChanges OnlySelection
    verify SelectedChanges RevisionAndUndo
    verify TriggerDelivery FreshTrigger
    verify TriggerDelivery SingleClaim
    verify TriggerGrant ValidGrant
    verify TriggerGrant NoLatePublish
    verify TaskInbox InboxScope
    verify TaskInbox CurrentInbox
    verify TaskInbox OpenOnce
    mutate Fleet HostBound 30 'connected /\ host = h' 'connected'
    mutate Fleet NoResurrection 39 'row + 1' 'row'
    mutate HostK FreshDiagnostics 47 'r = generation' 'TRUE'
    mutate HostSave SingleWinner 43 'disk = 0' 'TRUE'
    mutate HostSave RetrySafe 42 'THEN "release"' 'THEN "capture"'
    mutate Answers SingleAnswer 41 "revision' = w" 'TRUE'
    mutate HostSave ExternalSafe 67 'disk = Vacant' 'TRUE'
    mutate ReviewInputs CommonOrigin 20 'origin[f] = 1' 'TRUE'
    mutate ReviewInputs SameToolchain 21 'tool[f] = 1' 'TRUE'
    mutate ReviewFresh FreshResults 38 'ToString(i) = started' 'TRUE'
    mutate ReviewAccess AuthorizedOnly 47 'Eligible' 'TRUE'
    mutate ProjectProof StableInspection 34 'changes \cap Git = {}' 'TRUE'
    mutate ProjectProof BoundOutput 35 'changes \cap Output = {}' 'TRUE'
    mutate HistoryAccess LiveSearch 46 'Active(i)' 'TRUE'
    mutate HistoryAccess ScopedText 47 'body' 'TRUE'
    mutate ReviewedHandoff OnlyReviewed 34 'changes = {}' 'TRUE'
    mutate ManagedWrite ApprovedWrite 31 "IF saved'" 'IF TRUE'
    mutate ManagedWrite NoClobber 38 'disk = Vacant' 'TRUE'
    mutate ManagedPlan OrderedResume 30 'Dependencies(i) \subseteq doneSet' 'TRUE'
    mutate ManagedPlan BudgetBound 31 'cost + p <= N' 'TRUE'
    mutate LabResults CurrentLab 38 'invalid = {}' 'TRUE'
    mutate LabResults SameDiagnostic 34 "observed' = expected" 'TRUE'
    mutate PageCapture PrivatePreview 29 'unsafe = {}' 'TRUE'
    mutate PanelReads FreshSummary 34 'i = generation' 'TRUE'
    mutate PanelActions CurrentEntry 34 'invalid = {}' 'TRUE'
    mutate PanelActions SameSessionTarget 39 'replaced = {}' 'TRUE'
    mutate Navigation LocalOnly 29 'changes \cap Route = {}' 'TRUE'
    mutate Navigation LiveTerminal 31 'changes \cap Identity = {}' 'TRUE'
    mutate Navigation VerifiedLaunch 39 'changes \cap Invalid = {}' 'TRUE'
    mutate ParallelWave ReadyWave 29 'ordered /\ consent' 'consent'
    mutate ParallelWave OwnCheckout 35 'target = i' 'TRUE'
    mutate SelectedChanges OnlySelection 38 'invalid={}' 'TRUE'
    mutate SelectedChanges RevisionAndUndo 48 'approved /\ ~overlap' 'approved'
    mutate TriggerDelivery FreshTrigger 23 'latest[w] > 0' 'TRUE'
    mutate TriggerDelivery SingleClaim 31 'e \notin claims' 'TRUE'
    mutate TriggerGrant ValidGrant 24 'invalid={}' 'TRUE'
    mutate TriggerGrant NoLatePublish 31 'target="candidate"' 'TRUE'
    mutate TaskInbox InboxScope 30 'pending \/ state \in Bad' 'state \in Bad'
    mutate TaskInbox CurrentInbox 29 'invalid={}' 'TRUE'
    mutate TaskInbox OpenOnce 35 'i \notin used' 'TRUE'
    exit "$failed"
)
(cd ../.. && "$s/escape-hatches.sh" a3c006089e8bb92011c56447dfd6290de6823a84)
exit "$failed"
