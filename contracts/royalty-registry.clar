;; Identity Elastic Royalty Registry Contract
;; Maintains on-chain records for royalty agreements, beneficiaries, and proofs

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-rate (err u104))
(define-constant err-invalid-split (err u105))
(define-constant err-paused (err u106))
(define-constant err-invalid-beneficiary (err u107))
(define-constant err-insufficient-balance (err u108))

;; Rate constants (basis points: 10000 = 100%)
(define-constant max-royalty-rate u5000) ;; 50% maximum
(define-constant min-royalty-rate u100)  ;; 1% minimum
(define-constant basis-points u10000)

;; Data Variables
(define-data-var contract-paused bool false)
(define-data-var next-agreement-id uint u1)
(define-data-var next-claim-id uint u1)
(define-data-var total-agreements uint u0)
(define-data-var total-claims-processed uint u0)

;; Data Maps

;; Royalty Agreement Structure
(define-map royalty-agreements
  { agreement-id: uint }
  {
    creator: principal,
    base-rate: uint,
    min-elastic-rate: uint,
    max-elastic-rate: uint,
    current-rate: uint,
    total-revenue: uint,
    total-distributed: uint,
    created-at: uint,
    active: bool
  }
)

;; Beneficiary Structure
(define-map agreement-beneficiaries
  { agreement-id: uint, beneficiary: principal }
  {
    split-percentage: uint,
    total-claimed: uint,
    identity-verified: bool,
    added-at: uint
  }
)

;; Claim Records
(define-map claim-records
  { claim-id: uint }
  {
    agreement-id: uint,
    beneficiary: principal,
    amount: uint,
    rate-at-claim: uint,
    timestamp: uint,
    proof-hash: (buff 32)
  }
)

;; Agreement Revenue Tracking
(define-map agreement-revenue
  { agreement-id: uint }
  { pending-distribution: uint }
)

;; User Agreement Mapping
(define-map user-agreements
  { user: principal, index: uint }
  { agreement-id: uint }
)

(define-map user-agreement-count
  { user: principal }
  { count: uint }
)

;; Read-only functions

(define-read-only (get-agreement (agreement-id uint))
  (map-get? royalty-agreements { agreement-id: agreement-id })
)

(define-read-only (get-beneficiary-info (agreement-id uint) (beneficiary principal))
  (map-get? agreement-beneficiaries { agreement-id: agreement-id, beneficiary: beneficiary })
)

(define-read-only (get-claim-record (claim-id uint))
  (map-get? claim-records { claim-id: claim-id })
)

(define-read-only (get-pending-revenue (agreement-id uint))
  (default-to u0 
    (get pending-distribution 
      (map-get? agreement-revenue { agreement-id: agreement-id })
    )
  )
)

(define-read-only (is-contract-paused)
  (var-get contract-paused)
)

(define-read-only (get-total-agreements)
  (var-get total-agreements)
)

(define-read-only (get-total-claims)
  (var-get total-claims-processed)
)

(define-read-only (calculate-beneficiary-share (agreement-id uint) (beneficiary principal) (total-amount uint))
  (match (get-beneficiary-info agreement-id beneficiary)
    beneficiary-data
      (ok (/ (* total-amount (get split-percentage beneficiary-data)) basis-points))
    (err err-not-found)
  )
)

;; Public functions

(define-public (register-royalty-agreement 
    (base-rate uint) 
    (min-elastic uint) 
    (max-elastic uint)
  )
  (let
    (
      (agreement-id (var-get next-agreement-id))
      (user-count (default-to u0 (get count (map-get? user-agreement-count { user: tx-sender }))))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (and (>= base-rate min-royalty-rate) (<= base-rate max-royalty-rate)) err-invalid-rate)
    (asserts! (and (>= min-elastic min-royalty-rate) (<= max-elastic max-royalty-rate)) err-invalid-rate)
    (asserts! (<= min-elastic max-elastic) err-invalid-rate)
    
    (map-set royalty-agreements
      { agreement-id: agreement-id }
      {
        creator: tx-sender,
        base-rate: base-rate,
        min-elastic-rate: min-elastic,
        max-elastic-rate: max-elastic,
        current-rate: base-rate,
        total-revenue: u0,
        total-distributed: u0,
        created-at: stacks-block-height,
        active: true
      }
    )
    
    (map-set agreement-revenue
      { agreement-id: agreement-id }
      { pending-distribution: u0 }
    )
    
    (map-set user-agreements
      { user: tx-sender, index: user-count }
      { agreement-id: agreement-id }
    )
    
    (map-set user-agreement-count
      { user: tx-sender }
      { count: (+ user-count u1) }
    )
    
    (var-set next-agreement-id (+ agreement-id u1))
    (var-set total-agreements (+ (var-get total-agreements) u1))
    
    (ok agreement-id)
  )
)

(define-public (add-beneficiary (agreement-id uint) (beneficiary principal) (split-percentage uint))
  (let
    (
      (agreement (unwrap! (get-agreement agreement-id) err-not-found))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (is-eq tx-sender (get creator agreement)) err-unauthorized)
    (asserts! (get active agreement) err-not-found)
    (asserts! (and (> split-percentage u0) (<= split-percentage basis-points)) err-invalid-split)
    (asserts! (is-none (get-beneficiary-info agreement-id beneficiary)) err-already-exists)
    
    (map-set agreement-beneficiaries
      { agreement-id: agreement-id, beneficiary: beneficiary }
      {
        split-percentage: split-percentage,
        total-claimed: u0,
        identity-verified: false,
        added-at: stacks-block-height
      }
    )
    
    (ok true)
  )
)

(define-public (verify-beneficiary-identity (agreement-id uint) (beneficiary principal))
  (let
    (
      (agreement (unwrap! (get-agreement agreement-id) err-not-found))
      (beneficiary-data (unwrap! (get-beneficiary-info agreement-id beneficiary) err-not-found))
    )
    (asserts! (is-eq tx-sender (get creator agreement)) err-unauthorized)
    
    (map-set agreement-beneficiaries
      { agreement-id: agreement-id, beneficiary: beneficiary }
      (merge beneficiary-data { identity-verified: true })
    )
    
    (ok true)
  )
)

(define-public (record-revenue (agreement-id uint) (amount uint))
  (let
    (
      (agreement (unwrap! (get-agreement agreement-id) err-not-found))
      (current-pending (get-pending-revenue agreement-id))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (is-eq tx-sender (get creator agreement)) err-unauthorized)
    (asserts! (get active agreement) err-not-found)
    
    (map-set royalty-agreements
      { agreement-id: agreement-id }
      (merge agreement { total-revenue: (+ (get total-revenue agreement) amount) })
    )
    
    (map-set agreement-revenue
      { agreement-id: agreement-id }
      { pending-distribution: (+ current-pending amount) }
    )
    
    (ok true)
  )
)

(define-public (claim-royalty (agreement-id uint) (proof-hash (buff 32)))
  (let
    (
      (agreement (unwrap! (get-agreement agreement-id) err-not-found))
      (beneficiary-data (unwrap! (get-beneficiary-info agreement-id tx-sender) err-invalid-beneficiary))
      (pending-revenue (get-pending-revenue agreement-id))
      (claim-amount (unwrap! (calculate-beneficiary-share agreement-id tx-sender pending-revenue) err-not-found))
      (claim-id (var-get next-claim-id))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (get active agreement) err-not-found)
    (asserts! (get identity-verified beneficiary-data) err-unauthorized)
    (asserts! (> claim-amount u0) err-insufficient-balance)
    
    (map-set claim-records
      { claim-id: claim-id }
      {
        agreement-id: agreement-id,
        beneficiary: tx-sender,
        amount: claim-amount,
        rate-at-claim: (get current-rate agreement),
        timestamp: stacks-block-height,
        proof-hash: proof-hash
      }
    )
    
    (map-set agreement-beneficiaries
      { agreement-id: agreement-id, beneficiary: tx-sender }
      (merge beneficiary-data { total-claimed: (+ (get total-claimed beneficiary-data) claim-amount) })
    )
    
    (map-set royalty-agreements
      { agreement-id: agreement-id }
      (merge agreement { total-distributed: (+ (get total-distributed agreement) claim-amount) })
    )
    
    (map-set agreement-revenue
      { agreement-id: agreement-id }
      { pending-distribution: (- pending-revenue claim-amount) }
    )
    
    (var-set next-claim-id (+ claim-id u1))
    (var-set total-claims-processed (+ (var-get total-claims-processed) u1))
    
    (ok claim-amount)
  )
)

(define-public (adjust-elastic-rate (agreement-id uint) (new-rate uint))
  (let
    (
      (agreement (unwrap! (get-agreement agreement-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get creator agreement)) err-unauthorized)
    (asserts! (and (>= new-rate (get min-elastic-rate agreement)) 
                   (<= new-rate (get max-elastic-rate agreement))) err-invalid-rate)
    
    (map-set royalty-agreements
      { agreement-id: agreement-id }
      (merge agreement { current-rate: new-rate })
    )
    
    (ok true)
  )
)

(define-public (deactivate-agreement (agreement-id uint))
  (let
    (
      (agreement (unwrap! (get-agreement agreement-id) err-not-found))
    )
    (asserts! (is-eq tx-sender (get creator agreement)) err-unauthorized)
    
    (map-set royalty-agreements
      { agreement-id: agreement-id }
      (merge agreement { active: false })
    )
    
    (ok true)
  )
)

;; Admin functions

(define-public (toggle-contract-pause)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused (not (var-get contract-paused)))
    (ok (var-get contract-paused))
  )
)

;; title: royalty-registry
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

