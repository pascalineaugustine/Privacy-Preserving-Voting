;; Privacy-Preserving Voting Smart Contract
;; Implements anonymous voting with commitment-reveal scheme

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-poll-not-found (err u102))
(define-constant err-poll-closed (err u103))
(define-constant err-already-voted (err u104))
(define-constant err-invalid-option (err u105))
(define-constant err-reveal-phase-not-started (err u106))
(define-constant err-commitment-not-found (err u107))
(define-constant err-invalid-reveal (err u108))
(define-constant err-poll-active (err u109))
(define-constant err-already-registered (err u110))
(define-constant err-invalid-options-count (err u111))
(define-constant err-invalid-duration (err u112))
(define-constant err-invalid-input (err u113))

;; Data Variables
(define-data-var poll-counter uint u0)

;; Data Maps
(define-map polls
  uint
  {
    title: (string-ascii 100),
    description: (string-ascii 500),
    creator: principal,
    options-count: uint,
    start-block: uint,
    commit-end-block: uint,
    reveal-end-block: uint,
    is-active: bool,
    total-votes: uint
  }
)

(define-map poll-options
  {poll-id: uint, option-id: uint}
  {
    description: (string-ascii 200),
    vote-count: uint
  }
)

(define-map vote-commitments
  {poll-id: uint, voter: principal}
  {
    commitment-hash: (buff 32),
    revealed: bool,
    block-height: uint
  }
)

(define-map registered-voters
  {poll-id: uint, voter: principal}
  bool
)

(define-map vote-reveals
  {poll-id: uint, voter: principal}
  {
    option-id: uint,
    reveal-block: uint
  }
)

;; Read-only functions
(define-read-only (get-poll (poll-id uint))
  (map-get? polls poll-id)
)

(define-read-only (get-poll-option (poll-id uint) (option-id uint))
  (map-get? poll-options {poll-id: poll-id, option-id: option-id})
)

(define-read-only (get-commitment (poll-id uint) (voter principal))
  (map-get? vote-commitments {poll-id: poll-id, voter: voter})
)

(define-read-only (is-registered (poll-id uint) (voter principal))
  (default-to false (map-get? registered-voters {poll-id: poll-id, voter: voter}))
)

(define-read-only (get-vote-reveal (poll-id uint) (voter principal))
  (map-get? vote-reveals {poll-id: poll-id, voter: voter})
)

(define-read-only (get-poll-counter)
  (ok (var-get poll-counter))
)

(define-read-only (is-commit-phase (poll-id uint))
  (match (map-get? polls poll-id)
    poll (let ((current-block block-height))
           (ok (and (>= current-block (get start-block poll))
                    (< current-block (get commit-end-block poll))
                    (get is-active poll))))
    (err err-poll-not-found)
  )
)

(define-read-only (is-reveal-phase (poll-id uint))
  (match (map-get? polls poll-id)
    poll (let ((current-block block-height))
           (ok (and (>= current-block (get commit-end-block poll))
                    (< current-block (get reveal-end-block poll))
                    (get is-active poll))))
    (err err-poll-not-found)
  )
)

;; Private functions
(define-private (is-poll-creator (poll-id uint) (user principal))
  (match (map-get? polls poll-id)
    poll (is-eq (get creator poll) user)
    false
  )
)

(define-private (validate-string-ascii-100 (input (string-ascii 100)))
  (let ((input-len (len input)))
    (and (> input-len u0) (<= input-len u100))
  )
)

(define-private (validate-string-ascii-500 (input (string-ascii 500)))
  (let ((input-len (len input)))
    (and (> input-len u0) (<= input-len u500))
  )
)

(define-private (validate-string-ascii-200 (input (string-ascii 200)))
  (let ((input-len (len input)))
    (and (> input-len u0) (<= input-len u200))
  )
)

(define-private (validate-options (options (list 10 (string-ascii 200))))
  (and 
    (> (len options) u1)
    (<= (len options) u10)
    (is-none (index-of? options ""))
  )
)

(define-private (validate-buff-32 (input (buff 32)))
  (is-eq (len input) u32)
)

(define-private (add-poll-option-fold 
  (option (string-ascii 200)) 
  (state {poll-id: uint, counter: uint}))
  (let 
    (
      (poll-id (get poll-id state))
      (option-id (+ (get counter state) u1))
    )
    (begin
      (asserts! (validate-string-ascii-200 option) state)
      (map-set poll-options 
        {poll-id: poll-id, option-id: option-id}
        {description: option, vote-count: u0}
      )
      {poll-id: poll-id, counter: option-id}
    )
  )
)

;; Public functions
(define-public (create-poll 
  (title (string-ascii 100))
  (description (string-ascii 500))
  (options (list 10 (string-ascii 200)))
  (commit-duration uint)
  (reveal-duration uint))
  (let
    (
      (new-poll-id (+ (var-get poll-counter) u1))
      (start-block block-height)
      (commit-end (+ start-block commit-duration))
      (reveal-end (+ commit-end reveal-duration))
      (options-count (len options))
    )
    (asserts! (validate-string-ascii-100 title) err-invalid-input)
    (asserts! (validate-string-ascii-500 description) err-invalid-input)
    (asserts! (validate-options options) err-invalid-options-count)
    (asserts! (and (> commit-duration u0) (< commit-duration u100000)) err-invalid-duration)
    (asserts! (and (> reveal-duration u0) (< reveal-duration u100000)) err-invalid-duration)
    
    (map-set polls new-poll-id {
      title: title,
      description: description,
      creator: tx-sender,
      options-count: options-count,
      start-block: start-block,
      commit-end-block: commit-end,
      reveal-end-block: reveal-end,
      is-active: true,
      total-votes: u0
    })
    
    (fold add-poll-option-fold options {poll-id: new-poll-id, counter: u0})
    (var-set poll-counter new-poll-id)
    (ok new-poll-id)
  )
)

(define-public (register-voter (poll-id uint))
  (let ((poll (unwrap! (map-get? polls poll-id) err-poll-not-found)))
    (asserts! (get is-active poll) err-poll-closed)
    (asserts! (< block-height (get commit-end-block poll)) err-poll-closed)
    (asserts! (not (is-registered poll-id tx-sender)) err-already-registered)
    
    (map-set registered-voters {poll-id: poll-id, voter: tx-sender} true)
    (ok true)
  )
)

(define-public (commit-vote (poll-id uint) (commitment-hash (buff 32)))
  (let ((poll (unwrap! (map-get? polls poll-id) err-poll-not-found)))
    (asserts! (validate-buff-32 commitment-hash) err-invalid-input)
    (asserts! (get is-active poll) err-poll-closed)
    (asserts! (is-registered poll-id tx-sender) err-not-authorized)
    (asserts! (>= block-height (get start-block poll)) err-poll-closed)
    (asserts! (< block-height (get commit-end-block poll)) err-poll-closed)
    (asserts! (is-none (map-get? vote-commitments {poll-id: poll-id, voter: tx-sender})) 
              err-already-voted)
    
    (map-set vote-commitments 
      {poll-id: poll-id, voter: tx-sender}
      {
        commitment-hash: commitment-hash,
        revealed: false,
        block-height: block-height
      }
    )
    (ok true)
  )
)

(define-public (reveal-vote 
  (poll-id uint) 
  (option-id uint) 
  (salt (buff 32)))
  (let
    (
      (poll (unwrap! (map-get? polls poll-id) err-poll-not-found))
      (commitment (unwrap! (map-get? vote-commitments {poll-id: poll-id, voter: tx-sender}) 
                           err-commitment-not-found))
      (option (unwrap! (map-get? poll-options {poll-id: poll-id, option-id: option-id}) 
                       err-invalid-option))
      (computed-hash (sha256 (concat (concat (unwrap-panic (to-consensus-buff? option-id)) salt) 
                                     (unwrap-panic (to-consensus-buff? tx-sender)))))
    )
    (asserts! (validate-buff-32 salt) err-invalid-input)
    (asserts! (get is-active poll) err-poll-closed)
    (asserts! (>= block-height (get commit-end-block poll)) err-reveal-phase-not-started)
    (asserts! (< block-height (get reveal-end-block poll)) err-poll-closed)
    (asserts! (not (get revealed commitment)) err-already-voted)
    (asserts! (is-eq (get commitment-hash commitment) computed-hash) err-invalid-reveal)
    
    (map-set vote-commitments 
      {poll-id: poll-id, voter: tx-sender}
      (merge commitment {revealed: true})
    )
    
    (map-set poll-options 
      {poll-id: poll-id, option-id: option-id}
      (merge option {vote-count: (+ (get vote-count option) u1)})
    )
    
    (map-set vote-reveals
      {poll-id: poll-id, voter: tx-sender}
      {option-id: option-id, reveal-block: block-height}
    )
    
    (map-set polls poll-id 
      (merge poll {total-votes: (+ (get total-votes poll) u1)})
    )
    
    (ok true)
  )
)

(define-public (close-poll (poll-id uint))
  (let ((poll (unwrap! (map-get? polls poll-id) err-poll-not-found)))
    (asserts! (is-poll-creator poll-id tx-sender) err-not-authorized)
    (asserts! (get is-active poll) err-poll-closed)
    (asserts! (>= block-height (get reveal-end-block poll)) err-poll-active)
    
    (map-set polls poll-id (merge poll {is-active: false}))
    (ok true)
  )
)

(define-public (emergency-close-poll (poll-id uint))
  (let ((poll (unwrap! (map-get? polls poll-id) err-poll-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (get is-active poll) err-poll-closed)
    
    (map-set polls poll-id (merge poll {is-active: false}))
    (ok true)
  )
)