;; Governance Voting Module
;; A comprehensive voting system for organizational governance with weighted voting

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-proposal-not-found (err u102))
(define-constant err-voting-closed (err u103))
(define-constant err-already-voted (err u104))
(define-constant err-invalid-proposal (err u105))
(define-constant err-proposal-not-passed (err u106))
(define-constant err-already-executed (err u107))
(define-constant err-voting-active (err u108))
(define-constant err-invalid-weight (err u109))
(define-constant err-member-exists (err u110))

;; Proposal status constants
(define-constant status-active u1)
(define-constant status-passed u2)
(define-constant status-rejected u3)
(define-constant status-executed u4)

;; Data Variables
(define-data-var proposal-counter uint u0)
(define-data-var total-members uint u0)
(define-data-var approval-threshold uint u60) ;; 60% approval required

;; Data Maps
(define-map proposals
  uint
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-utf8 500),
    start-block: uint,
    end-block: uint,
    yes-votes: uint,
    no-votes: uint,
    status: uint,
    executed: bool
  }
)

(define-map votes
  { proposal-id: uint, voter: principal }
  { vote: bool, weight: uint, block-height: uint }
)

(define-map members
  principal
  { weight: uint, joined-at: uint, active: bool }
)

(define-map member-proposal-count
  principal
  uint
)

;; Read-only functions

(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-member (member principal))
  (map-get? members member)
)

(define-read-only (get-proposal-count)
  (ok (var-get proposal-counter))
)

(define-read-only (get-total-members)
  (ok (var-get total-members))
)

(define-read-only (get-approval-threshold)
  (ok (var-get approval-threshold))
)

(define-read-only (is-voting-active (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal
      (is-eq (get status proposal) status-active)
    false
  )
)

(define-read-only (calculate-vote-percentage (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal
      (let
        (
          (total-votes (+ (get yes-votes proposal) (get no-votes proposal)))
        )
        (if (> total-votes u0)
          (ok (* (/ (* (get yes-votes proposal) u100) total-votes) u1))
          (ok u0)
        )
      )
    err-proposal-not-found
  )
)

(define-read-only (has-voted (proposal-id uint) (voter principal))
  (is-some (map-get? votes { proposal-id: proposal-id, voter: voter }))
)

(define-read-only (get-member-proposals (member principal))
  (default-to u0 (map-get? member-proposal-count member))
)

;; Public functions

(define-public (register-member (member principal) (weight uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> weight u0) err-invalid-weight)
    (asserts! (is-none (map-get? members member)) err-member-exists)
    (map-set members member {
      weight: weight,
      joined-at: stacks-block-height,
      active: true
    })
    (var-set total-members (+ (var-get total-members) u1))
    (ok true)
  )
)

(define-public (update-member-weight (member principal) (new-weight uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-weight u0) err-invalid-weight)
    (match (map-get? members member)
      current-member
        (begin
          (map-set members member (merge current-member { weight: new-weight }))
          (ok true)
        )
      err-not-authorized
    )
  )
)

(define-public (create-proposal
    (title (string-ascii 100))
    (description (string-utf8 500))
    (voting-duration uint)
  )
  (let
    (
      (proposal-id (+ (var-get proposal-counter) u1))
      (start-block stacks-block-height)
      (end-block (+ stacks-block-height voting-duration))
    )
    (asserts! (is-some (map-get? members tx-sender)) err-not-authorized)
    (asserts! (> voting-duration u0) err-invalid-proposal)
    (map-set proposals proposal-id {
      proposer: tx-sender,
      title: title,
      description: description,
      start-block: start-block,
      end-block: end-block,
      yes-votes: u0,
      no-votes: u0,
      status: status-active,
      executed: false
    })
    (map-set member-proposal-count tx-sender
      (+ (get-member-proposals tx-sender) u1)
    )
    (var-set proposal-counter proposal-id)
    (ok proposal-id)
  )
)

(define-public (cast-vote (proposal-id uint) (vote-yes bool))
  (let
    (
      (member-data (unwrap! (map-get? members tx-sender) err-not-authorized))
      (vote-weight (get weight member-data))
      (proposal (unwrap! (map-get? proposals proposal-id) err-proposal-not-found))
    )
    (asserts! (get active member-data) err-not-authorized)
    (asserts! (is-eq (get status proposal) status-active) err-voting-closed)
    (asserts! (<= stacks-block-height (get end-block proposal)) err-voting-closed)
    (asserts! (>= stacks-block-height (get start-block proposal)) err-voting-closed)
    (asserts! (not (has-voted proposal-id tx-sender)) err-already-voted)
    (map-set votes
      { proposal-id: proposal-id, voter: tx-sender }
      { vote: vote-yes, weight: vote-weight, block-height: stacks-block-height }
    )
    (if vote-yes
      (map-set proposals proposal-id
        (merge proposal { yes-votes: (+ (get yes-votes proposal) vote-weight) })
      )
      (map-set proposals proposal-id
        (merge proposal { no-votes: (+ (get no-votes proposal) vote-weight) })
      )
    )
    (ok true)
  )
)

(define-public (finalize-proposal (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal
      (let
        (
          (total-votes (+ (get yes-votes proposal) (get no-votes proposal)))
          (yes-percentage (if (> total-votes u0)
            (/ (* (get yes-votes proposal) u100) total-votes)
            u0
          ))
        )
        (asserts! (> stacks-block-height (get end-block proposal)) err-voting-active)
        (asserts! (is-eq (get status proposal) status-active) err-already-executed)
        (if (>= yes-percentage (var-get approval-threshold))
          (begin
            (map-set proposals proposal-id (merge proposal { status: status-passed }))
            (ok true)
          )
          (begin
            (map-set proposals proposal-id (merge proposal { status: status-rejected }))
            (ok false)
          )
        )
      )
    err-proposal-not-found
  )
)

(define-public (execute-proposal (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal
      (begin
        (asserts! (is-eq (get status proposal) status-passed) err-proposal-not-passed)
        (asserts! (not (get executed proposal)) err-already-executed)
        (map-set proposals proposal-id
          (merge proposal { status: status-executed, executed: true })
        )
        (ok true)
      )
    err-proposal-not-found
  )
)

(define-public (set-approval-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (and (<= new-threshold u100) (> new-threshold u0)) err-invalid-proposal)
    (var-set approval-threshold new-threshold)
    (ok true)
  )
)

(define-public (deactivate-member (member principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? members member)
      current-member
        (begin
          (map-set members member (merge current-member { active: false }))
          (ok true)
        )
      err-not-authorized
    )
  )
)

(define-public (activate-member (member principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? members member)
      current-member
        (begin
          (map-set members member (merge current-member { active: true }))
          (ok true)
        )
      err-not-authorized
    )
  )
)

;; title: governance-voting-module
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

