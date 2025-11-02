;; Inundation Payouts Contract
;; Manages parametric insurance payouts based on storm surge inundation depth and duration

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-invalid-policy (err u301))
(define-constant err-invalid-tier (err u302))
(define-constant err-insufficient-funds (err u303))
(define-constant err-policy-exists (err u304))
(define-constant err-policy-expired (err u305))
(define-constant err-already-claimed (err u306))
(define-constant err-threshold-not-met (err u307))
(define-constant err-invalid-amount (err u308))

;; Data Variables
(define-data-var policy-count uint u0)
(define-data-var payout-tier-count uint u0)
(define-data-var claim-count uint u0)
(define-data-var total-pool uint u0)

;; Data Maps
(define-map policies
  { policy-id: uint }
  {
    holder: principal,
    segment-id: uint,
    coverage-amount: uint,
    premium-paid: uint,
    start-height: uint,
    end-height: uint,
    active: bool,
    tier-id: uint
  }
)

(define-map payout-tiers
  { tier-id: uint }
  {
    name: (string-ascii 30),
    min-depth: int,
    min-duration: uint,
    payout-percentage: uint,
    active: bool
  }
)

(define-map claims
  { policy-id: uint, event-timestamp: uint }
  {
    claim-id: uint,
    inundation-depth: int,
    duration: uint,
    observed-level: int,
    payout-amount: uint,
    claimed-at: uint,
    processed: bool
  }
)

(define-map policy-holder-list
  { holder: principal, index: uint }
  { policy-id: uint }
)

(define-map holder-policy-count
  { holder: principal }
  { count: uint }
)

(define-map fund-contributions
  { contributor: principal }
  { total-contributed: uint }
)

;; Authorization
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-policy-holder (policy-id uint))
  (match (map-get? policies { policy-id: policy-id })
    policy (is-eq tx-sender (get holder policy))
    false
  )
)

;; Payout Tier Management
(define-public (create-payout-tier (name (string-ascii 30)) (min-depth int) (min-duration uint) (payout-pct uint))
  (let
    (
      (new-tier-id (+ (var-get payout-tier-count) u1))
    )
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (<= payout-pct u100) err-invalid-tier)
    (asserts! (> min-duration u0) err-invalid-tier)
    
    (map-set payout-tiers
      { tier-id: new-tier-id }
      {
        name: name,
        min-depth: min-depth,
        min-duration: min-duration,
        payout-percentage: payout-pct,
        active: true
      }
    )
    
    (var-set payout-tier-count new-tier-id)
    (ok new-tier-id)
  )
)

;; Fund Management
(define-public (contribute-to-pool (amount uint))
  (let
    (
      (current-contribution (default-to u0 (get total-contributed (map-get? fund-contributions { contributor: tx-sender }))))
    )
    (asserts! (> amount u0) err-invalid-amount)
    
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    (map-set fund-contributions
      { contributor: tx-sender }
      { total-contributed: (+ current-contribution amount) }
    )
    
    (var-set total-pool (+ (var-get total-pool) amount))
    (ok amount)
  )
)

;; Policy Management
(define-public (purchase-policy (segment-id uint) (coverage-amount uint) (premium uint) (duration uint) (tier-id uint))
  (let
    (
      (new-policy-id (+ (var-get policy-count) u1))
      (holder-count (default-to u0 (get count (map-get? holder-policy-count { holder: tx-sender }))))
      (tier (unwrap! (map-get? payout-tiers { tier-id: tier-id }) err-invalid-tier))
    )
    (asserts! (get active tier) err-invalid-tier)
    (asserts! (> coverage-amount u0) err-invalid-amount)
    (asserts! (> premium u0) err-invalid-amount)
    (asserts! (> duration u0) err-invalid-policy)
    
    (try! (stx-transfer? premium tx-sender (as-contract tx-sender)))
    
    (map-set policies
      { policy-id: new-policy-id }
      {
        holder: tx-sender,
        segment-id: segment-id,
        coverage-amount: coverage-amount,
        premium-paid: premium,
        start-height: stacks-block-height,
        end-height: (+ stacks-block-height duration),
        active: true,
        tier-id: tier-id
      }
    )
    
    (map-set policy-holder-list
      { holder: tx-sender, index: holder-count }
      { policy-id: new-policy-id }
    )
    
    (map-set holder-policy-count
      { holder: tx-sender }
      { count: (+ holder-count u1) }
    )
    
    (var-set total-pool (+ (var-get total-pool) premium))
    (var-set policy-count new-policy-id)
    (ok new-policy-id)
  )
)

;; Claims Processing
(define-public (file-claim (policy-id uint) (event-timestamp uint) (inundation-depth int) (duration uint) (observed-level int))
  (let
    (
      (policy (unwrap! (map-get? policies { policy-id: policy-id }) err-invalid-policy))
      (tier (unwrap! (map-get? payout-tiers { tier-id: (get tier-id policy) }) err-invalid-tier))
      (new-claim-id (+ (var-get claim-count) u1))
    )
    (asserts! (is-policy-holder policy-id) err-owner-only)
    (asserts! (get active policy) err-policy-expired)
    (asserts! (>= stacks-block-height (get start-height policy)) err-policy-expired)
    (asserts! (<= stacks-block-height (get end-height policy)) err-policy-expired)
    (asserts! (is-none (map-get? claims { policy-id: policy-id, event-timestamp: event-timestamp })) err-already-claimed)
    (asserts! (>= inundation-depth (get min-depth tier)) err-threshold-not-met)
    (asserts! (>= duration (get min-duration tier)) err-threshold-not-met)
    
    (let
      (
        (payout-amount (/ (* (get coverage-amount policy) (get payout-percentage tier)) u100))
      )
      (asserts! (<= payout-amount (var-get total-pool)) err-insufficient-funds)
      
      (map-set claims
        { policy-id: policy-id, event-timestamp: event-timestamp }
        {
          claim-id: new-claim-id,
          inundation-depth: inundation-depth,
          duration: duration,
          observed-level: observed-level,
          payout-amount: payout-amount,
          claimed-at: stacks-block-height,
          processed: false
        }
      )
      
      (var-set claim-count new-claim-id)
      (ok new-claim-id)
    )
  )
)

(define-public (process-claim (policy-id uint) (event-timestamp uint))
  (let
    (
      (claim (unwrap! (map-get? claims { policy-id: policy-id, event-timestamp: event-timestamp }) err-invalid-policy))
      (policy (unwrap! (map-get? policies { policy-id: policy-id }) err-invalid-policy))
      (payout (get payout-amount claim))
    )
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (not (get processed claim)) err-already-claimed)
    (asserts! (<= payout (var-get total-pool)) err-insufficient-funds)
    
    (try! (as-contract (stx-transfer? payout tx-sender (get holder policy))))
    
    (map-set claims
      { policy-id: policy-id, event-timestamp: event-timestamp }
      (merge claim { processed: true })
    )
    
    (var-set total-pool (- (var-get total-pool) payout))
    (ok payout)
  )
)

;; Read-Only Functions
(define-read-only (get-policy (policy-id uint))
  (map-get? policies { policy-id: policy-id })
)

(define-read-only (get-payout-tier (tier-id uint))
  (map-get? payout-tiers { tier-id: tier-id })
)

(define-read-only (get-claim (policy-id uint) (event-timestamp uint))
  (map-get? claims { policy-id: policy-id, event-timestamp: event-timestamp })
)

(define-read-only (get-holder-policy-count (holder principal))
  (ok (default-to u0 (get count (map-get? holder-policy-count { holder: holder }))))
)

(define-read-only (get-holder-policy-by-index (holder principal) (index uint))
  (map-get? policy-holder-list { holder: holder, index: index })
)

(define-read-only (get-pool-balance)
  (ok (var-get total-pool))
)

(define-read-only (get-policy-count)
  (ok (var-get policy-count))
)

(define-read-only (get-claim-count)
  (ok (var-get claim-count))
)

(define-read-only (get-contribution (contributor principal))
  (ok (default-to u0 (get total-contributed (map-get? fund-contributions { contributor: contributor }))))
)

;; title: inundation-payouts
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

