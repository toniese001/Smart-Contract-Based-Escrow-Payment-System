;; Prefect Platform Smart Contract-Based Escrow Payment System
;; Version: 1.0.0
;; Description: Escrow system for secure payments between clients and service providers

;; Define contract constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INVALID_ESCROW (err u101))
(define-constant ERR_INSUFFICIENT_FUNDS (err u102))
(define-constant ERR_ESCROW_NOT_ACTIVE (err u103))
(define-constant ERR_ESCROW_ALREADY_RESOLVED (err u104))
(define-constant ERR_INVALID_PARTICIPANT (err u105))
(define-constant ERR_ESCROW_EXPIRED (err u106))
(define-constant ERR_INVALID_AMOUNT (err u107))
(define-constant ERR_DISPUTE_PERIOD_ACTIVE (err u108))

;; Define escrow statuses
(define-constant STATUS_PENDING u0)
(define-constant STATUS_FUNDED u1)
(define-constant STATUS_COMPLETED u2)
(define-constant STATUS_DISPUTED u3)
(define-constant STATUS_CANCELLED u4)
(define-constant STATUS_RELEASED u5)

;; Platform fee (2% = 200 basis points)
(define-constant PLATFORM_FEE_BASIS_POINTS u200)
(define-constant BASIS_POINTS_DIVISOR u10000)

;; Dispute resolution period (in contract calls)
(define-constant DISPUTE_RESOLUTION_PERIOD u100)

;; Data structures
(define-map escrows
  { escrow-id: uint }
  {
    client: principal,
    provider: principal,
    amount: uint,
    fee: uint,
    description: (string-utf8 256),
    status: uint,
    created-at: uint,
    completion-deadline: uint,
    dispute-raised-at: (optional uint),
    arbitrator: (optional principal)
  }
)

(define-map escrow-funds
  { escrow-id: uint }
  { locked-amount: uint }
)

(define-map user-escrow-count
  { user: principal }
  { count: uint }
)

(define-map dispute-votes
  { escrow-id: uint, voter: principal }
  { vote: bool, timestamp: uint }
)

(define-map arbitrators
  { arbitrator: principal }
  { active: bool, reputation: uint }
)

;; Contract variables
(define-data-var next-escrow-id uint u1)
(define-data-var platform-treasury principal CONTRACT_OWNER)
(define-data-var contract-call-counter uint u0)

;; Helper function to increment call counter (replaces block height)
(define-private (increment-call-counter)
  (begin
    (var-set contract-call-counter (+ (var-get contract-call-counter) u1))
    (var-get contract-call-counter)
  )
)

;; Helper function to calculate platform fee
(define-private (calculate-fee (amount uint))
  (/ (* amount PLATFORM_FEE_BASIS_POINTS) BASIS_POINTS_DIVISOR)
)

;; Helper function to get current timestamp equivalent
(define-private (get-current-time)
  (increment-call-counter)
)

;; Helper function to check if user is authorized
(define-private (is-authorized-user (escrow-id uint) (user principal))
  (match (map-get? escrows { escrow-id: escrow-id })
    escrow-data (or 
      (is-eq user (get client escrow-data))
      (is-eq user (get provider escrow-data))
      (is-eq user CONTRACT_OWNER)
    )
    false
  )
)

;; Get escrow details
(define-read-only (get-escrow (escrow-id uint))
  (map-get? escrows { escrow-id: escrow-id })
)

;; Get escrow funds
(define-read-only (get-escrow-funds (escrow-id uint))
  (map-get? escrow-funds { escrow-id: escrow-id })
)

;; Get user escrow count
(define-read-only (get-user-escrow-count (user principal))
  (default-to u0 (get count (map-get? user-escrow-count { user: user })))
)

;; Create new escrow
(define-public (create-escrow (provider principal) (amount uint) (description (string-utf8 256)) (deadline uint))
  (let (
    (escrow-id (var-get next-escrow-id))
    (current-time (get-current-time))
    (fee (calculate-fee amount))
    (client tx-sender)
  )
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (> deadline current-time) ERR_INVALID_ESCROW)
    (asserts! (not (is-eq client provider)) ERR_INVALID_PARTICIPANT)
    
    ;; Create escrow record
    (map-set escrows
      { escrow-id: escrow-id }
      {
        client: client,
        provider: provider,
        amount: amount,
        fee: fee,
        description: description,
        status: STATUS_PENDING,
        created-at: current-time,
        completion-deadline: deadline,
        dispute-raised-at: none,
        arbitrator: none
      }
    )
    
    ;; Update counters
    (var-set next-escrow-id (+ escrow-id u1))
    (map-set user-escrow-count 
      { user: client } 
      { count: (+ (get-user-escrow-count client) u1) }
    )
    
    (ok escrow-id)
  )
)

;; Fund escrow (client deposits funds)
(define-public (fund-escrow (escrow-id uint))
  (let (
    (escrow-data (unwrap! (map-get? escrows { escrow-id: escrow-id }) ERR_INVALID_ESCROW))
    (total-amount (+ (get amount escrow-data) (get fee escrow-data)))
  )
    (asserts! (is-eq tx-sender (get client escrow-data)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status escrow-data) STATUS_PENDING) ERR_ESCROW_NOT_ACTIVE)
    (asserts! (>= (stx-get-balance tx-sender) total-amount) ERR_INSUFFICIENT_FUNDS)
    
    ;; Transfer funds to contract
    (try! (stx-transfer? total-amount tx-sender (as-contract tx-sender)))
    
    ;; Update escrow status and lock funds
    (map-set escrows
      { escrow-id: escrow-id }
      (merge escrow-data { status: STATUS_FUNDED })
    )
    
    (map-set escrow-funds
      { escrow-id: escrow-id }
      { locked-amount: total-amount }
    )
    
    (ok true)
  )
)

;; Mark work as completed (provider calls this)
(define-public (mark-completed (escrow-id uint))
  (let (
    (escrow-data (unwrap! (map-get? escrows { escrow-id: escrow-id }) ERR_INVALID_ESCROW))
    (current-time (get-current-time))
  )
    (asserts! (is-eq tx-sender (get provider escrow-data)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status escrow-data) STATUS_FUNDED) ERR_ESCROW_NOT_ACTIVE)
    (asserts! (< current-time (get completion-deadline escrow-data)) ERR_ESCROW_EXPIRED)
    
    ;; Update escrow status
    (map-set escrows
      { escrow-id: escrow-id }
      (merge escrow-data { status: STATUS_COMPLETED })
    )
    
    (ok true)
  )
)

;; Release funds to provider (client approves work)
(define-public (release-funds (escrow-id uint))
  (let (
    (escrow-data (unwrap! (map-get? escrows { escrow-id: escrow-id }) ERR_INVALID_ESCROW))
    (fund-data (unwrap! (map-get? escrow-funds { escrow-id: escrow-id }) ERR_INVALID_ESCROW))
    (provider-amount (get amount escrow-data))
    (platform-fee (get fee escrow-data))
    (treasury (var-get platform-treasury))
  )
    (asserts! (is-eq tx-sender (get client escrow-data)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status escrow-data) STATUS_COMPLETED) ERR_ESCROW_NOT_ACTIVE)
    
    ;; Transfer funds to provider
    (try! (as-contract (stx-transfer? provider-amount tx-sender (get provider escrow-data))))
    
    ;; Transfer fee to platform treasury
    (try! (as-contract (stx-transfer? platform-fee tx-sender treasury)))
    
    ;; Update escrow status
    (map-set escrows
      { escrow-id: escrow-id }
      (merge escrow-data { status: STATUS_RELEASED })
    )
    
    ;; Clear locked funds
    (map-delete escrow-funds { escrow-id: escrow-id })
    
    (ok true)
  )
)

;; Raise dispute
(define-public (raise-dispute (escrow-id uint) (arbitrator principal))
  (let (
    (escrow-data (unwrap! (map-get? escrows { escrow-id: escrow-id }) ERR_INVALID_ESCROW))
    (current-time (get-current-time))
  )
    (asserts! (is-authorized-user escrow-id tx-sender) ERR_UNAUTHORIZED)
    (asserts! (or 
      (is-eq (get status escrow-data) STATUS_FUNDED)
      (is-eq (get status escrow-data) STATUS_COMPLETED)
    ) ERR_ESCROW_NOT_ACTIVE)
    (asserts! (default-to true (get active (map-get? arbitrators { arbitrator: arbitrator }))) ERR_INVALID_PARTICIPANT)
    
    ;; Update escrow with dispute information
    (map-set escrows
      { escrow-id: escrow-id }
      (merge escrow-data { 
        status: STATUS_DISPUTED,
        dispute-raised-at: (some current-time),
        arbitrator: (some arbitrator)
      })
    )
    
    (ok true)
  )
)

;; Resolve dispute (arbitrator only)
(define-public (resolve-dispute (escrow-id uint) (award-to-provider bool))
  (let (
    (escrow-data (unwrap! (map-get? escrows { escrow-id: escrow-id }) ERR_INVALID_ESCROW))
    (fund-data (unwrap! (map-get? escrow-funds { escrow-id: escrow-id }) ERR_INVALID_ESCROW))
    (arbitrator (unwrap! (get arbitrator escrow-data) ERR_UNAUTHORIZED))
    (provider-amount (get amount escrow-data))
    (platform-fee (get fee escrow-data))
    (treasury (var-get platform-treasury))
  )
    (asserts! (is-eq tx-sender arbitrator) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status escrow-data) STATUS_DISPUTED) ERR_ESCROW_NOT_ACTIVE)
    
    (if award-to-provider
      ;; Award to provider
      (begin
        (try! (as-contract (stx-transfer? provider-amount tx-sender (get provider escrow-data))))
        (try! (as-contract (stx-transfer? platform-fee tx-sender treasury)))
      )
      ;; Refund to client (minus platform fee for dispute processing)
      (begin
        (try! (as-contract (stx-transfer? provider-amount tx-sender (get client escrow-data))))
        (try! (as-contract (stx-transfer? platform-fee tx-sender treasury)))
      )
    )
    
    ;; Update escrow status
    (map-set escrows
      { escrow-id: escrow-id }
      (merge escrow-data { status: STATUS_RELEASED })
    )
    
    ;; Clear locked funds
    (map-delete escrow-funds { escrow-id: escrow-id })
    
    (ok true)
  )
)

;; Cancel escrow (before funding or by mutual agreement)
(define-public (cancel-escrow (escrow-id uint))
  (let (
    (escrow-data (unwrap! (map-get? escrows { escrow-id: escrow-id }) ERR_INVALID_ESCROW))
    (fund-data (map-get? escrow-funds { escrow-id: escrow-id }))
  )
    (asserts! (or 
      (is-eq tx-sender (get client escrow-data))
      (is-eq tx-sender (get provider escrow-data))
      (is-eq tx-sender CONTRACT_OWNER)
    ) ERR_UNAUTHORIZED)
    
    ;; If funded, refund the client
    (match fund-data
      funds (begin
        (asserts! (is-eq (get status escrow-data) STATUS_FUNDED) ERR_ESCROW_ALREADY_RESOLVED)
        (try! (as-contract (stx-transfer? (get locked-amount funds) tx-sender (get client escrow-data))))
        (map-delete escrow-funds { escrow-id: escrow-id })
      )
      (asserts! (is-eq (get status escrow-data) STATUS_PENDING) ERR_ESCROW_ALREADY_RESOLVED)
    )
    
    ;; Update escrow status
    (map-set escrows
      { escrow-id: escrow-id }
      (merge escrow-data { status: STATUS_CANCELLED })
    )
    
    (ok true)
  )
)

;; Emergency refund (contract owner only, for exceptional cases)
(define-public (emergency-refund (escrow-id uint))
  (let (
    (escrow-data (unwrap! (map-get? escrows { escrow-id: escrow-id }) ERR_INVALID_ESCROW))
    (fund-data (unwrap! (map-get? escrow-funds { escrow-id: escrow-id }) ERR_INVALID_ESCROW))
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    
    ;; Refund to client
    (try! (as-contract (stx-transfer? (get locked-amount fund-data) tx-sender (get client escrow-data))))
    
    ;; Update escrow status
    (map-set escrows
      { escrow-id: escrow-id }
      (merge escrow-data { status: STATUS_CANCELLED })
    )
    
    ;; Clear locked funds
    (map-delete escrow-funds { escrow-id: escrow-id })
    
    (ok true)
  )
)

;; Register arbitrator
(define-public (register-arbitrator (arbitrator principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (map-set arbitrators
      { arbitrator: arbitrator }
      { active: true, reputation: u0 }
    )
    (ok true)
  )
)

;; Update platform treasury
(define-public (update-treasury (new-treasury principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (var-set platform-treasury new-treasury)
    (ok true)
  )
)

;; Get contract stats
(define-read-only (get-contract-stats)
  {
    next-escrow-id: (var-get next-escrow-id),
    platform-treasury: (var-get platform-treasury),
    call-counter: (var-get contract-call-counter)
  }
)

;; Check if arbitrator is active
(define-read-only (is-active-arbitrator (arbitrator principal))
  (default-to false (get active (map-get? arbitrators { arbitrator: arbitrator })))
)