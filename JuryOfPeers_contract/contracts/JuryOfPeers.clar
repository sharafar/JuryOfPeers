;; title: JuryOfPeers
;; version: 1.0.0
;; summary: Transparent selection mechanics for research publications and conference talks
;; description: Provides on-chain jury selection, submission review, and acceptance
;;              decisions for research publication slots and conference talk proposals.

;; =====================
;; Constants
;; =====================

;; Contract owner
(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-ALREADY-REGISTERED (err u101))
(define-constant ERR-NOT-REGISTERED (err u102))
(define-constant ERR-SUBMISSION-NOT-FOUND (err u103))
(define-constant ERR-SESSION-NOT-FOUND (err u104))
(define-constant ERR-SESSION-NOT-ACTIVE (err u105))
(define-constant ERR-ALREADY-VOTED (err u106))
(define-constant ERR-NOT-JUROR (err u107))
(define-constant ERR-INVALID-SCORE (err u108))
(define-constant ERR-VOTING-CLOSED (err u109))
(define-constant ERR-VOTING-OPEN (err u110))
(define-constant ERR-JURY-ALREADY-SELECTED (err u111))
(define-constant ERR-NOT-ENOUGH-REVIEWERS (err u112))
(define-constant ERR-INVALID-INPUT (err u113))
(define-constant ERR-ALREADY-SUBMITTED (err u114))

;; Session status values
(define-constant STATUS-ACCEPTING u0)
(define-constant STATUS-REVIEWING u1)
(define-constant STATUS-DECIDED u2)

;; Jury size per session
(define-constant JURY-SIZE u5)

;; Minimum score for acceptance (out of 10, averaged across jurors)
(define-constant ACCEPTANCE-THRESHOLD u6)

;; =====================
;; Data Variables
;; =====================

(define-data-var session-counter uint u0)
(define-data-var submission-counter uint u0)
(define-data-var reviewer-count uint u0)

;; =====================
;; Data Maps
;; =====================

;; Reviewer registry: principal -> profile
(define-map reviewers
  principal
  {
    name: (string-ascii 64),
    expertise: (string-ascii 128),
    registered-at: uint,
    reviewer-index: uint
  }
)

;; Index -> reviewer principal (for selection by index)
(define-map reviewer-by-index uint principal)

;; Review sessions (e.g. a conference or journal issue)
(define-map sessions
  uint
  {
    title: (string-ascii 128),
    organizer: principal,
    status: uint,
    created-at: uint,
    jury-seed: uint,
    jury-selected: bool,
    slots-available: uint
  }
)

;; Submissions: submission-id -> details
(define-map submissions
  uint
  {
    session-id: uint,
    author: principal,
    title: (string-ascii 128),
    content-hash: (buff 32),
    submitted-at: uint,
    total-score: uint,
    vote-count: uint,
    accepted: bool
  }
)

;; Track submissions per author per session to prevent duplicates
(define-map author-session-submissions
  { author: principal, session-id: uint }
  uint
)

;; Jury assignments: session-id + juror-index -> principal
(define-map jury-assignments
  { session-id: uint, juror-index: uint }
  principal
)

;; Track whether a principal is a juror for a session
(define-map session-jurors
  { session-id: uint, juror: principal }
  bool
)

;; Votes: juror + submission-id -> score
(define-map votes
  { juror: principal, submission-id: uint }
  { score: uint, comment-hash: (buff 32) }
)

;; Track submission count per session
(define-map session-submission-count uint uint)

;; =====================
;; Private Functions
;; =====================

;; Check if caller is the contract owner
(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

;; Pseudo-random number using on-chain data
(define-private (pseudo-random (seed uint) (nonce uint))
  (let
    (
      (hash-input (concat
        (unwrap-panic (to-consensus-buff? stacks-block-height))
        (unwrap-panic (to-consensus-buff? (+ seed nonce)))
      ))
      (hash-result (sha256 hash-input))
    )
    (buff-to-uint-be (unwrap-panic (as-max-len? hash-result u16)))
  )
)

;; =====================
;; Public Functions
;; =====================

;; Register as a reviewer
(define-public (register-reviewer (name (string-ascii 64)) (expertise (string-ascii 128)))
  (let
    (
      (current-count (var-get reviewer-count))
    )
    (asserts! (> (len name) u0) ERR-INVALID-INPUT)
    (asserts! (is-none (map-get? reviewers tx-sender)) ERR-ALREADY-REGISTERED)
    (map-set reviewers tx-sender {
      name: name,
      expertise: expertise,
      registered-at: stacks-block-height,
      reviewer-index: current-count
    })
    (map-set reviewer-by-index current-count tx-sender)
    (var-set reviewer-count (+ current-count u1))
    (ok current-count)
  )
)

;; Create a new review session (organizer only or contract owner)
(define-public (create-session (title (string-ascii 128)) (slots uint))
  (let
    (
      (session-id (var-get session-counter))
    )
    (asserts! (> (len title) u0) ERR-INVALID-INPUT)
    (asserts! (> slots u0) ERR-INVALID-INPUT)
    (map-set sessions session-id {
      title: title,
      organizer: tx-sender,
      status: STATUS-ACCEPTING,
      created-at: stacks-block-height,
      jury-seed: u0,
      jury-selected: false,
      slots-available: slots
    })
    (map-set session-submission-count session-id u0)
    (var-set session-counter (+ session-id u1))
    (ok session-id)
  )
)

;; Submit a paper or talk proposal to a session
(define-public (submit-proposal
  (session-id uint)
  (title (string-ascii 128))
  (content-hash (buff 32))
)
  (let
    (
      (session (unwrap! (map-get? sessions session-id) ERR-SESSION-NOT-FOUND))
      (sub-id (var-get submission-counter))
      (current-sub-count (default-to u0 (map-get? session-submission-count session-id)))
    )
    (asserts! (is-eq (get status session) STATUS-ACCEPTING) ERR-SESSION-NOT-ACTIVE)
    (asserts! (> (len title) u0) ERR-INVALID-INPUT)
    (asserts! (is-none (map-get? author-session-submissions { author: tx-sender, session-id: session-id }))
              ERR-ALREADY-SUBMITTED)
    (map-set submissions sub-id {
      session-id: session-id,
      author: tx-sender,
      title: title,
      content-hash: content-hash,
      submitted-at: stacks-block-height,
      total-score: u0,
      vote-count: u0,
      accepted: false
    })
    (map-set author-session-submissions { author: tx-sender, session-id: session-id } sub-id)
    (map-set session-submission-count session-id (+ current-sub-count u1))
    (var-set submission-counter (+ sub-id u1))
    (ok sub-id)
  )
)

;; Select jury for a session (organizer or contract owner)
;; Uses block-height as entropy source for transparent, deterministic selection
(define-public (select-jury (session-id uint) (seed uint))
  (let
    (
      (session (unwrap! (map-get? sessions session-id) ERR-SESSION-NOT-FOUND))
      (total-reviewers (var-get reviewer-count))
    )
    (asserts! (or (is-eq tx-sender (get organizer session)) (is-contract-owner))
              ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status session) STATUS-ACCEPTING) ERR-SESSION-NOT-ACTIVE)
    (asserts! (not (get jury-selected session)) ERR-JURY-ALREADY-SELECTED)
    (asserts! (>= total-reviewers JURY-SIZE) ERR-NOT-ENOUGH-REVIEWERS)

    ;; Select 5 jurors using pseudo-random indices
    (let
      (
        (idx0 (mod (pseudo-random seed u0) total-reviewers))
        (idx1 (mod (+ idx0 u1 (mod (pseudo-random seed u1) (- total-reviewers u1))) total-reviewers))
        (idx2 (mod (+ idx1 u1 (mod (pseudo-random seed u2) (- total-reviewers u2))) total-reviewers))
        (idx3 (mod (+ idx2 u1 (mod (pseudo-random seed u3) (- total-reviewers u3))) total-reviewers))
        (idx4 (mod (+ idx3 u1 (mod (pseudo-random seed u4) (- total-reviewers u4))) total-reviewers))
        (juror0 (unwrap-panic (map-get? reviewer-by-index idx0)))
        (juror1 (unwrap-panic (map-get? reviewer-by-index idx1)))
        (juror2 (unwrap-panic (map-get? reviewer-by-index idx2)))
        (juror3 (unwrap-panic (map-get? reviewer-by-index idx3)))
        (juror4 (unwrap-panic (map-get? reviewer-by-index idx4)))
      )
      ;; Assign jurors to session
      (map-set jury-assignments { session-id: session-id, juror-index: u0 } juror0)
      (map-set jury-assignments { session-id: session-id, juror-index: u1 } juror1)
      (map-set jury-assignments { session-id: session-id, juror-index: u2 } juror2)
      (map-set jury-assignments { session-id: session-id, juror-index: u3 } juror3)
      (map-set jury-assignments { session-id: session-id, juror-index: u4 } juror4)

      ;; Mark jurors in lookup map
      (map-set session-jurors { session-id: session-id, juror: juror0 } true)
      (map-set session-jurors { session-id: session-id, juror: juror1 } true)
      (map-set session-jurors { session-id: session-id, juror: juror2 } true)
      (map-set session-jurors { session-id: session-id, juror: juror3 } true)
      (map-set session-jurors { session-id: session-id, juror: juror4 } true)

      ;; Update session to reviewing status
      (map-set sessions session-id (merge session {
        status: STATUS-REVIEWING,
        jury-seed: seed,
        jury-selected: true
      }))

      (ok true)
    )
  )
)

;; Cast a vote on a submission (jurors only)
(define-public (cast-vote
  (submission-id uint)
  (score uint)
  (comment-hash (buff 32))
)
  (let
    (
      (submission (unwrap! (map-get? submissions submission-id) ERR-SUBMISSION-NOT-FOUND))
      (session (unwrap! (map-get? sessions (get session-id submission)) ERR-SESSION-NOT-FOUND))
    )
    (asserts! (is-eq (get status session) STATUS-REVIEWING) ERR-VOTING-CLOSED)
    (asserts! (default-to false (map-get? session-jurors { session-id: (get session-id submission), juror: tx-sender }))
              ERR-NOT-JUROR)
    (asserts! (is-none (map-get? votes { juror: tx-sender, submission-id: submission-id }))
              ERR-ALREADY-VOTED)
    (asserts! (and (>= score u1) (<= score u10)) ERR-INVALID-SCORE)

    ;; Record vote
    (map-set votes { juror: tx-sender, submission-id: submission-id }
      { score: score, comment-hash: comment-hash })

    ;; Update submission scores
    (map-set submissions submission-id (merge submission {
      total-score: (+ (get total-score submission) score),
      vote-count: (+ (get vote-count submission) u1)
    }))

    (ok true)
  )
)

;; Finalize a submission's acceptance (organizer or contract owner)
;; Called after all votes are in; marks accepted if average score >= threshold
(define-public (finalize-submission (session-id uint) (submission-id uint))
  (let
    (
      (session (unwrap! (map-get? sessions session-id) ERR-SESSION-NOT-FOUND))
      (submission (unwrap! (map-get? submissions submission-id) ERR-SUBMISSION-NOT-FOUND))
    )
    (asserts! (or (is-eq tx-sender (get organizer session)) (is-contract-owner))
              ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status session) STATUS-REVIEWING) ERR-VOTING-CLOSED)
    (asserts! (is-eq (get session-id submission) session-id) ERR-INVALID-INPUT)
    (asserts! (> (get vote-count submission) u0) ERR-VOTING-OPEN)

    (let
      (
        (avg-score (/ (get total-score submission) (get vote-count submission)))
        (is-accepted (>= avg-score ACCEPTANCE-THRESHOLD))
      )
      (map-set submissions submission-id (merge submission {
        accepted: is-accepted
      }))
      (ok is-accepted)
    )
  )
)

;; Close a session (organizer or contract owner)
(define-public (close-session (session-id uint))
  (let
    (
      (session (unwrap! (map-get? sessions session-id) ERR-SESSION-NOT-FOUND))
    )
    (asserts! (or (is-eq tx-sender (get organizer session)) (is-contract-owner))
              ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status session) STATUS-REVIEWING) ERR-SESSION-NOT-ACTIVE)
    (map-set sessions session-id (merge session {
      status: STATUS-DECIDED
    }))
    (ok true)
  )
)

;; =====================
;; Read-Only Functions
;; =====================

;; Get session details
(define-read-only (get-session (session-id uint))
  (map-get? sessions session-id)
)

;; Get submission details
(define-read-only (get-submission (submission-id uint))
  (map-get? submissions submission-id)
)

;; Get reviewer profile
(define-read-only (get-reviewer (reviewer principal))
  (map-get? reviewers reviewer)
)

;; Check if a principal is a juror for a session
(define-read-only (is-juror (session-id uint) (juror principal))
  (default-to false (map-get? session-jurors { session-id: session-id, juror: juror }))
)

;; Get a juror assignment by index
(define-read-only (get-jury-member (session-id uint) (juror-index uint))
  (map-get? jury-assignments { session-id: session-id, juror-index: juror-index })
)

;; Get a vote
(define-read-only (get-vote (juror principal) (submission-id uint))
  (map-get? votes { juror: juror, submission-id: submission-id })
)

;; Get total number of sessions
(define-read-only (get-session-count)
  (var-get session-counter)
)

;; Get total number of submissions
(define-read-only (get-submission-count)
  (var-get submission-counter)
)

;; Get total number of registered reviewers
(define-read-only (get-reviewer-count)
  (var-get reviewer-count)
)

;; Get submission count for a session
(define-read-only (get-session-submission-count (session-id uint))
  (default-to u0 (map-get? session-submission-count session-id))
)

;; Get submission average score (returns 0 if no votes)
(define-read-only (get-submission-avg-score (submission-id uint))
  (let
    (
      (submission (unwrap! (map-get? submissions submission-id) (err u0)))
    )
    (if (is-eq (get vote-count submission) u0)
      (ok u0)
      (ok (/ (get total-score submission) (get vote-count submission)))
    )
  )
)
