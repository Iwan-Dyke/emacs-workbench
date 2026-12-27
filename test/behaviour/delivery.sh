# shellcheck shell=bash
# Sourced by test/run-behaviour-tests.sh in the disposable test environment.

seed_delivery() {
    assert_true "save the six-person plan before creating the first frame" \
        '(progn (load (expand-file-name "~/bin/delivery-plan.el") nil t)
                (workbench-delivery--store (workbench-test-delivery-plan) nil) t)'
}

delivery_check() {
    assert_true "$1" "(with-selected-window (get-buffer-window \"*command-centre*\" t) $2)"
}

test_delivery() {
    info "── Workflow delivery ──"
    TIMEOUT=14
    assert_true "the shared worker has finished" \
        '(progn (load (expand-file-name "~/bin/delivery-steps.el") nil t) (wb-delivery-ready))'
    delivery_check "open to team outcomes and separate outside WIP" '(wb-delivery-overview-p)'
    delivery_check "one ranked child search and one evidence batch replace per-ticket requests" \
        '(and (= 1 (wb-delivery-calls "stories")) (= 1 (wb-delivery-calls "batch"))
              (= 1 (wb-delivery-calls "starts")) (= 1 (wb-delivery-calls "assigned"))
              (= 1 (wb-delivery-calls "tasks")) (= 0 (wb-delivery-calls "assigned-cli"))
              (= 0 (wb-delivery-calls "detail")) (= 0 (wb-delivery-calls "unexpected")))'
    delivery_check "the Org cache gets only personal WIP" \
        '(equal (workbench-delivery--keys (workbench-jira-cache-tickets)) (quote ("WB-101")))'
    delivery_check "Matrix text and graphics keep the selected Story without a Jira refresh" \
        '(wb-delivery-themes)'
    delivery_check "the finder respects PACE remaps and opens the selected Feature in Emacs" \
        '(let ((rows (workbench-actions--choices)))
           (and (assoc "Support another workflow" rows)
                (not (assoc "Start typing" rows))
                (eq (key-binding "?") (quote workbench-delivery-help))
                (progn (execute-kbd-macro (vconcat (kbd "SPC ?") "ticket details" (kbd "RET")))
                       (eq workbench-delivery--page (quote source)))
                (equal (workbench-delivery--key) "WB-10")
                (wb-delivery-key "q") (wb-delivery-overview-p)))'
    delivery_check "Enter or l enters tickets, i inspects the selection, h or q returns to its Feature" \
        '(wb-delivery-branch)'
    delivery_check "Tab pins separate reports and Shift-Tab folds all after a refresh" \
        '(wb-delivery-report)'
    delivery_check "H reveals only the rest of the last week in place on Canvas and text" \
        '(wb-delivery-week)'
    delivery_check "one batch clocks parallel Stories, recovers and keeps Feature WIP at one" \
        '(wb-delivery-parallel)'
    delivery_check "Task limits span the workflow and T i q returns to the selected Story" \
        '(wb-delivery-tasks)'
    delivery_check "a workflow without Stories opens all non-Features in place and flags unapproved types" \
        '(wb-delivery-mixed-work)'
    delivery_check "a failed Task search is incomplete until a verified refresh" \
        '(wb-delivery-tasks-failure)'
    delivery_check "narrow window and zoom preserve the selected workflow" '(wb-delivery-resize)'
    delivery_check "expand the native tree and return to the overview" \
        '(and (wb-delivery-key "e" "e" "TAB") (wb-delivery-seen "WB-110")
              (wb-delivery-seen "Dependency")
              (wb-delivery-key "TAB" "e") (wb-delivery-overview-p))'
    delivery_check "yesterday's comment opens its own evidence and returns to the same event" \
        '(and (wb-delivery-key "y" "k")
              (equal (workbench-delivery--key) "WB-103")
              (looking-at-p " *WB-103 +Jules commented")
              (let ((event workbench-delivery--target))
                (and (wb-delivery-detail) (equal "C" workbench-delivery--selected)
                     (wb-delivery-seen "Support confirmed the report is live.")
                     (wb-delivery-key "q")
                     (equal event workbench-delivery--target)))
              (wb-delivery-key "o") (equal "A" workbench-delivery--selected))'
    delivery_check "a dependency links to the right workflow and back to the exact signal" \
        '(and (wb-delivery-key "t") (wb-delivery-seen "Platform access request WB-210")
              (equal (workbench-delivery--key) "WB-102")
              (wb-delivery-detail) (equal "B" workbench-delivery--selected)
              (wb-delivery-seen "Noor (lead)") (wb-delivery-key "c")
              (let ((start (window-start)))
                (and (> start 1) (wb-delivery-refresh)
                     (= start (window-start))
                     (eq (get-text-property (point) (quote delivery-section)) (quote comments))))
              (wb-delivery-key "q")
              (equal "A" workbench-delivery--selected)
              (eq workbench-delivery--page (quote signals))
              (equal (workbench-delivery--key) "WB-102") (wb-delivery-key "o"))'
    delivery_check "the selected Story survives a background refresh" \
        '(and (wb-delivery-key "n" "j") (equal (workbench-delivery--key) "WB-110")
              (wb-delivery-seen "Needs value") (wb-delivery-seen "Prepared")
              (let ((before (window-start)))
                (and (wb-delivery-refresh) (equal (workbench-delivery--key) "WB-110")
                     (= (window-start) before)))
              (wb-delivery-key "o"))'
    delivery_check "Feature includes Done, In Progress and ranked To Do, with Backlog separate" \
        '(and (wb-delivery-key "f") (wb-delivery-seen "WB-108") (wb-delivery-seen "WB-101")
              (wb-delivery-seen "WB-106") (wb-delivery-seen "WB-110")
              (not (wb-delivery-seen "Retire legacy exports"))
              (wb-delivery-key "u") (wb-delivery-seen "Retire legacy exports")
              (wb-delivery-key "o"))'
    delivery_check "inspect the current outcome, recorded value and chronological comments" \
        '(and (wb-delivery-detail) (wb-delivery-key "v")
              (wb-delivery-seen "Finance can close the books without manual checks.")
              (wb-delivery-key "c") (wb-delivery-seen "The last three sample days now balance.")
              (wb-delivery-key "d") (wb-delivery-seen "Business benefit:")
              (wb-delivery-key "q" "o"))'
    delivery_check "an unchanged redraw and refresh reuse verified fields and comments" \
        '(let ((details (wb-delivery-calls "detail")) (batches (wb-delivery-calls "batch")))
           (and (wb-delivery-detail) (wb-delivery-key "r") (wb-delivery-refresh)
                (= details (wb-delivery-calls "detail")) (= batches (wb-delivery-calls "batch"))
                (wb-delivery-key "o")))'
    delivery_check "i and Return show the full issue inside Emacs without a second read" \
        '(wb-delivery-ticket-check)'
    delivery_check "Tab follows the parent in Emacs and q returns to the selected link" \
        '(wb-delivery-follow-link)'
    delivery_check "a partial thread fetches older full comments on demand, in order" \
        '(wb-delivery-thread)'
    delivery_check "the active older Story still counts once and has a separate owner" \
        '(and (wb-delivery-key "j") (wb-delivery-detail) (wb-delivery-seen "Violation")
              (wb-delivery-seen "Harper") (wb-delivery-seen "Grant read access")
              (wb-delivery-seen "Jira assignee") (wb-delivery-seen "Platform access team"))'
    delivery_check "support, move and return without issuing a Jira request" '(wb-delivery-allocation)'
    delivery_check "a prepared next pull is deliberate and local only" '(wb-delivery-start)'
    delivery_check "the reference board has four stages and returns to delivery" \
        '(and (wb-delivery-key "b")
              (if (workbench-cc-canvas-available-p)
                  (and (= 4 (length (plist-get (plist-get workbench-cc-canvas--state :model) :columns)))
                       (eq (key-binding "/") (quote workbench-cc-canvas-find)))
                (wb-delivery-seen "Next for development"))
              (wb-delivery-key "q") (eq workbench-delivery--page (quote overview)))'
    delivery_check "unavailable queue disables choosing work and retains last success" \
        '(wb-delivery-failure "next")'
    delivery_check "failed comments are distinct from no comments" '(wb-delivery-failure "comments")'
    delivery_check "a failed Feature read leaves progress unknown" '(wb-delivery-failure "stories")'
    delivery_check "I and Return on the board preserve the selected ticket on return" \
        '(wb-delivery-board-inspect)'
    delivery_check "search and page Jira people, cancel, then m j k Return saves one local revision" \
        '(wb-delivery-directory-check)'
    delivery_check "directory refusal keeps verified suggestions and permits a name-only move" \
        '(wb-delivery-directory-denied)'

    info "Restarting the isolated daemon against the same private plan"
    timeout 3 emacsclient --socket-name "$SOCKET" --eval "(kill-emacs)" >/dev/null 2>&1 || true
    stop_test_process "$CLIENT_PID"
    stop_test_process "$DAEMON_PID"
    start_daemon
    trigger_startup
    assert_true "fresh daemon loads its work profile" \
        '(progn (load (expand-file-name "~/bin/delivery-steps.el") nil t) (wb-delivery-ready))'
    delivery_check "home, support, chosen work and unchanged Jira facts survive a restart" \
        '(and (wb-delivery-support-check)
              (equal (plist-get (plist-get (wb-delivery-row "C") :flow) :items) (quote ("WB-105")))
              (= 3 (plist-get workbench-delivery--model :wip)))'
    delivery_check "only chosen Jira and name-only allocations survive restart" \
        '(and (= 8 (length (plist-get workbench-delivery--plan :people)))
              (equal "A" (plist-get (workbench-delivery--person workbench-delivery--plan "jira:nine") :home))
              (let ((local (car (last (plist-get workbench-delivery--plan :people)))))
                (and (string-prefix-p "local:" (plist-get local :id))
                     (equal "Alex" (plist-get local :name)) (equal "C" (plist-get local :home))))
              (not workbench-delivery--directory))'
    delivery_check "explicit linking keeps the local workflow without adding a duplicate" \
        '(wb-delivery-connect)'
    delivery_check "expand an empty workflow in place, link a Feature, allocate a lead and rename" \
        '(wb-delivery-setup)'
    delivery_check "C-c e opens mapped code and tests, then q restores PACE without another request" \
        '(progn (load (expand-file-name "~/bin/links-steps.el") nil t)
                (wb-links-work-journey))'
}
