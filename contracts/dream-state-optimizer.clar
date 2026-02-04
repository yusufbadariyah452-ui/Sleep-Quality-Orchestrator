;; title: dream-state-optimizer
;; version: 1.0.0
;; summary: Allocates computational resources dynamically during deep sleep phases
;; description: This contract monitors REM cycle data and adjusts infrastructure capacity
;;              to maximize efficiency while minimizing costs during low-activity periods.

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-INVALID-PHASE (err u101))
(define-constant ERR-INVALID-ALLOCATION (err u102))
(define-constant ERR-ALREADY-INITIALIZED (err u103))
(define-constant ERR-NOT-INITIALIZED (err u104))
(define-constant ERR-INVALID-PERCENTAGE (err u105))
(define-constant ERR-USER-NOT-FOUND (err u106))
(define-constant ERR-INVALID-DURATION (err u107))

;; Sleep phases
(define-constant PHASE-AWAKE u0)
(define-constant PHASE-LIGHT-SLEEP u1)
(define-constant PHASE-DEEP-SLEEP u2)
(define-constant PHASE-REM-SLEEP u3)

;; Resource allocation percentages (0-100)
(define-constant ALLOCATION-AWAKE u100)
(define-constant ALLOCATION-LIGHT u75)
(define-constant ALLOCATION-DEEP u40)
(define-constant ALLOCATION-REM u60)

;; Data Variables
(define-data-var contract-initialized bool false)
(define-data-var total-users uint u0)
(define-data-var global-resource-cap uint u10000)
(define-data-var current-global-allocation uint u10000)
(define-data-var optimization-enabled bool true)

;; Data Maps
(define-map user-sleep-data
  { user-id: principal }
  {
    current-phase: uint,
    phase-start-block: uint,
    phase-duration: uint,
    allocated-resources: uint,
    total-rem-cycles: uint,
    last-updated: uint
  }
)

(define-map sleep-phase-history
  { user-id: principal, sequence: uint }
  {
    phase-type: uint,
    start-block: uint,
    end-block: uint,
    resource-allocation: uint,
    efficiency-score: uint
  }
)

(define-map user-resource-quota
  { user-id: principal }
  {
    max-allocation: uint,
    current-usage: uint,
    quota-remaining: uint
  }
)

(define-map infrastructure-metrics
  { metric-id: uint }
  {
    total-capacity: uint,
    utilized-capacity: uint,
    cost-per-unit: uint,
    timestamp: uint
  }
)

;; Public Functions

;; Initialize the optimizer with base configuration
(define-public (initialize-optimizer (initial-cap uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get contract-initialized)) ERR-ALREADY-INITIALIZED)
    (asserts! (> initial-cap u0) ERR-INVALID-ALLOCATION)
    (var-set global-resource-cap initial-cap)
    (var-set current-global-allocation initial-cap)
    (var-set contract-initialized true)
    (ok true)
  )
)

;; Register a new user with initial sleep data
(define-public (register-user (initial-quota uint))
  (let
    (
      (user tx-sender)
      (current-count (var-get total-users))
    )
    (asserts! (var-get contract-initialized) ERR-NOT-INITIALIZED)
    (asserts! (<= initial-quota (var-get global-resource-cap)) ERR-INVALID-ALLOCATION)
    (map-set user-sleep-data
      { user-id: user }
      {
        current-phase: PHASE-AWAKE,
        phase-start-block: stacks-block-height,
        phase-duration: u0,
        allocated-resources: u0,
        total-rem-cycles: u0,
        last-updated: stacks-block-height
      }
    )
    (map-set user-resource-quota
      { user-id: user }
      {
        max-allocation: initial-quota,
        current-usage: u0,
        quota-remaining: initial-quota
      }
    )
    (var-set total-users (+ current-count u1))
    (ok true)
  )
)

;; Record a new sleep phase for the user
(define-public (record-sleep-phase (phase uint) (duration uint))
  (let
    (
      (user tx-sender)
      (user-data (unwrap! (map-get? user-sleep-data { user-id: user }) ERR-USER-NOT-FOUND))
      (new-allocation (calculate-allocation-for-phase phase))
    )
    (asserts! (var-get contract-initialized) ERR-NOT-INITIALIZED)
    (asserts! (<= phase PHASE-REM-SLEEP) ERR-INVALID-PHASE)
    (asserts! (> duration u0) ERR-INVALID-DURATION)
    (map-set user-sleep-data
      { user-id: user }
      {
        current-phase: phase,
        phase-start-block: stacks-block-height,
        phase-duration: duration,
        allocated-resources: new-allocation,
        total-rem-cycles: (if (is-eq phase PHASE-REM-SLEEP)
          (+ (get total-rem-cycles user-data) u1)
          (get total-rem-cycles user-data)
        ),
        last-updated: stacks-block-height
      }
    )
    (ok new-allocation)
  )
)

;; Calculate and update resource allocation based on current sleep state
(define-public (calculate-resource-allocation)
  (let
    (
      (user tx-sender)
      (user-data (unwrap! (map-get? user-sleep-data { user-id: user }) ERR-USER-NOT-FOUND))
      (quota-data (unwrap! (map-get? user-resource-quota { user-id: user }) ERR-USER-NOT-FOUND))
      (current-phase (get current-phase user-data))
      (base-allocation (get max-allocation quota-data))
      (phase-multiplier (get-phase-multiplier current-phase))
      (calculated-allocation (/ (* base-allocation phase-multiplier) u100))
    )
    (asserts! (var-get contract-initialized) ERR-NOT-INITIALIZED)
    (asserts! (var-get optimization-enabled) ERR-NOT-AUTHORIZED)
    (map-set user-resource-quota
      { user-id: user }
      (merge quota-data { current-usage: calculated-allocation })
    )
    (ok calculated-allocation)
  )
)

;; Scale infrastructure resources based on aggregated sleep data
(define-public (scale-infrastructure (target-allocation uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (var-get contract-initialized) ERR-NOT-INITIALIZED)
    (asserts! (<= target-allocation (var-get global-resource-cap)) ERR-INVALID-ALLOCATION)
    (var-set current-global-allocation target-allocation)
    (map-set infrastructure-metrics
      { metric-id: stacks-block-height }
      {
        total-capacity: (var-get global-resource-cap),
        utilized-capacity: target-allocation,
        cost-per-unit: u10,
        timestamp: stacks-block-height
      }
    )
    (ok target-allocation)
  )
)

;; Toggle optimization on/off
(define-public (toggle-optimization (enabled bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set optimization-enabled enabled)
    (ok enabled)
  )
)

;; Read-only Functions

;; Get current allocation status for a user
(define-read-only (get-current-allocation (user principal))
  (map-get? user-sleep-data { user-id: user })
)

;; Get user resource quota information
(define-read-only (get-user-quota (user principal))
  (map-get? user-resource-quota { user-id: user })
)

;; Get global resource statistics
(define-read-only (get-global-stats)
  {
    total-users: (var-get total-users),
    global-cap: (var-get global-resource-cap),
    current-allocation: (var-get current-global-allocation),
    optimization-enabled: (var-get optimization-enabled)
  }
)

;; Get infrastructure metrics for a specific block
(define-read-only (get-infrastructure-metrics (metric-id uint))
  (map-get? infrastructure-metrics { metric-id: metric-id })
)

;; Check if contract is initialized
(define-read-only (is-initialized)
  (var-get contract-initialized)
)

;; Private Functions

;; Calculate allocation percentage for a given sleep phase
(define-private (calculate-allocation-for-phase (phase uint))
  (if (is-eq phase PHASE-AWAKE)
    ALLOCATION-AWAKE
    (if (is-eq phase PHASE-LIGHT-SLEEP)
      ALLOCATION-LIGHT
      (if (is-eq phase PHASE-DEEP-SLEEP)
        ALLOCATION-DEEP
        ALLOCATION-REM
      )
    )
  )
)

;; Get phase multiplier for resource calculation
(define-private (get-phase-multiplier (phase uint))
  (if (is-eq phase PHASE-AWAKE)
    u100
    (if (is-eq phase PHASE-LIGHT-SLEEP)
      u75
      (if (is-eq phase PHASE-DEEP-SLEEP)
        u40
        u60
      )
    )
  )
)
