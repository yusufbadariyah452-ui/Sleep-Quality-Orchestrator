;; title: snooze-circuit-breaker
;; version: 1.0.0
;; summary: Delays or blocks deployments when sleep debt exceeds predefined thresholds
;; description: This contract ensures that critical infrastructure changes are only made
;;              when team members are well-rested and cognitively optimal.

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-ALREADY-INITIALIZED (err u201))
(define-constant ERR-NOT-INITIALIZED (err u202))
(define-constant ERR-DEPLOYMENT-BLOCKED (err u203))
(define-constant ERR-INVALID-THRESHOLD (err u204))
(define-constant ERR-USER-NOT-REGISTERED (err u205))
(define-constant ERR-INVALID-DEBT-VALUE (err u206))
(define-constant ERR-OVERRIDE-NOT-ALLOWED (err u207))
(define-constant ERR-INVALID-SEVERITY (err u208))
(define-constant ERR-DEPLOYMENT-NOT-FOUND (err u209))

;; Sleep debt thresholds (in hours)
(define-constant THRESHOLD-LOW u2)
(define-constant THRESHOLD-MEDIUM u4)
(define-constant THRESHOLD-HIGH u6)
(define-constant THRESHOLD-CRITICAL u8)

;; Deployment severity levels
(define-constant SEVERITY-MINOR u1)
(define-constant SEVERITY-MODERATE u2)
(define-constant SEVERITY-MAJOR u3)
(define-constant SEVERITY-CRITICAL u4)

;; Circuit breaker states
(define-constant STATE-OPEN u0)      ;; Deployments allowed
(define-constant STATE-HALF-OPEN u1) ;; Deployments restricted
(define-constant STATE-CLOSED u2)    ;; Deployments blocked

;; Data Variables
(define-data-var contract-initialized bool false)
(define-data-var circuit-state uint STATE-OPEN)
(define-data-var global-sleep-debt-threshold uint THRESHOLD-MEDIUM)
(define-data-var total-registered-users uint u0)
(define-data-var total-deployments-blocked uint u0)
(define-data-var emergency-override-enabled bool false)
(define-data-var override-expiry-block uint u0)

;; Data Maps
(define-map user-sleep-debt
  { user-id: principal }
  {
    current-debt: uint,
    last-updated: uint,
    consecutive-debt-days: uint,
    total-debt-accumulated: uint,
    is-critical: bool
  }
)

(define-map deployment-requests
  { deployment-id: uint }
  {
    requester: principal,
    severity: uint,
    requested-at: uint,
    approved: bool,
    blocked-reason: (string-ascii 100),
    override-used: bool
  }
)

(define-map team-health-metrics
  { metric-block: uint }
  {
    average-sleep-debt: uint,
    users-at-risk: uint,
    circuit-state: uint,
    deployments-attempted: uint,
    deployments-blocked: uint
  }
)

(define-map user-deployment-history
  { user-id: principal, deployment-id: uint }
  {
    was-approved: bool,
    sleep-debt-at-request: uint,
    timestamp: uint
  }
)

(define-map override-requests
  { request-id: uint }
  {
    requester: principal,
    reason: (string-ascii 200),
    approved: bool,
    approved-by: (optional principal),
    timestamp: uint
  }
)

;; Public Functions

;; Initialize the circuit breaker with configuration
(define-public (initialize-circuit-breaker (debt-threshold uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (not (var-get contract-initialized)) ERR-ALREADY-INITIALIZED)
    (asserts! (and (>= debt-threshold THRESHOLD-LOW) (<= debt-threshold THRESHOLD-CRITICAL)) ERR-INVALID-THRESHOLD)
    (var-set global-sleep-debt-threshold debt-threshold)
    (var-set contract-initialized true)
    (var-set circuit-state STATE-OPEN)
    (ok true)
  )
)

;; Register a user in the system
(define-public (register-user)
  (let
    (
      (user tx-sender)
      (current-count (var-get total-registered-users))
    )
    (asserts! (var-get contract-initialized) ERR-NOT-INITIALIZED)
    (map-set user-sleep-debt
      { user-id: user }
      {
        current-debt: u0,
        last-updated: stacks-block-height,
        consecutive-debt-days: u0,
        total-debt-accumulated: u0,
        is-critical: false
      }
    )
    (var-set total-registered-users (+ current-count u1))
    (ok true)
  )
)

;; Record sleep debt for a user
(define-public (record-sleep-debt (debt-hours uint))
  (let
    (
      (user tx-sender)
      (user-data (unwrap! (map-get? user-sleep-debt { user-id: user }) ERR-USER-NOT-REGISTERED))
      (is-critical (>= debt-hours THRESHOLD-CRITICAL))
    )
    (asserts! (var-get contract-initialized) ERR-NOT-INITIALIZED)
    (asserts! (<= debt-hours u24) ERR-INVALID-DEBT-VALUE)
    (map-set user-sleep-debt
      { user-id: user }
      {
        current-debt: debt-hours,
        last-updated: stacks-block-height,
        consecutive-debt-days: (if (> debt-hours u0)
          (+ (get consecutive-debt-days user-data) u1)
          u0
        ),
        total-debt-accumulated: (+ (get total-debt-accumulated user-data) debt-hours),
        is-critical: is-critical
      }
    )
    (try! (update-circuit-state))
    (ok debt-hours)
  )
)

;; Check if deployment is approved based on sleep debt
(define-public (check-deployment-approval (deployment-id uint) (severity uint))
  (let
    (
      (user tx-sender)
      (user-data (unwrap! (map-get? user-sleep-debt { user-id: user }) ERR-USER-NOT-REGISTERED))
      (current-debt (get current-debt user-data))
      (threshold (var-get global-sleep-debt-threshold))
      (override-active (and (var-get emergency-override-enabled) (< stacks-block-height (var-get override-expiry-block))))
      (is-approved (or override-active (and (< current-debt threshold) (not (get is-critical user-data)))))
    )
    (asserts! (var-get contract-initialized) ERR-NOT-INITIALIZED)
    (asserts! (and (>= severity SEVERITY-MINOR) (<= severity SEVERITY-CRITICAL)) ERR-INVALID-SEVERITY)
    (map-set deployment-requests
      { deployment-id: deployment-id }
      {
        requester: user,
        severity: severity,
        requested-at: stacks-block-height,
        approved: is-approved,
        blocked-reason: (if is-approved "" "Sleep debt exceeds threshold"),
        override-used: override-active
      }
    )
    (map-set user-deployment-history
      { user-id: user, deployment-id: deployment-id }
      {
        was-approved: is-approved,
        sleep-debt-at-request: current-debt,
        timestamp: stacks-block-height
      }
    )
    (if (not is-approved)
      (var-set total-deployments-blocked (+ (var-get total-deployments-blocked) u1))
      true
    )
    (if is-approved
      (ok true)
      ERR-DEPLOYMENT-BLOCKED
    )
  )
)

;; Request emergency override for critical deployments
(define-public (request-emergency-override (request-id uint) (reason (string-ascii 200)) (duration-blocks uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (var-get contract-initialized) ERR-NOT-INITIALIZED)
    (asserts! (> duration-blocks u0) ERR-OVERRIDE-NOT-ALLOWED)
    (var-set emergency-override-enabled true)
    (var-set override-expiry-block (+ stacks-block-height duration-blocks))
    (map-set override-requests
      { request-id: request-id }
      {
        requester: tx-sender,
        reason: reason,
        approved: true,
        approved-by: (some tx-sender),
        timestamp: stacks-block-height
      }
    )
    (ok true)
  )
)

;; Update the circuit breaker state based on current conditions
(define-public (update-circuit-state)
  (let
    (
      (avg-debt (calculate-average-debt))
      (threshold (var-get global-sleep-debt-threshold))
      (new-state (determine-circuit-state avg-debt threshold))
    )
    (asserts! (var-get contract-initialized) ERR-NOT-INITIALIZED)
    (var-set circuit-state new-state)
    (ok new-state)
  )
)

;; Disable emergency override
(define-public (disable-override)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set emergency-override-enabled false)
    (var-set override-expiry-block u0)
    (ok true)
  )
)

;; Read-only Functions

;; Get team health status
(define-read-only (get-team-health-status)
  {
    total-users: (var-get total-registered-users),
    circuit-state: (var-get circuit-state),
    sleep-debt-threshold: (var-get global-sleep-debt-threshold),
    total-blocked: (var-get total-deployments-blocked),
    override-active: (var-get emergency-override-enabled)
  }
)

;; Get user sleep debt information
(define-read-only (get-user-sleep-debt (user principal))
  (map-get? user-sleep-debt { user-id: user })
)

;; Get deployment request details
(define-read-only (get-deployment-details (deployment-id uint))
  (map-get? deployment-requests { deployment-id: deployment-id })
)

;; Check if deployments are currently allowed
(define-read-only (are-deployments-allowed)
  (or
    (is-eq (var-get circuit-state) STATE-OPEN)
    (and (var-get emergency-override-enabled) (< stacks-block-height (var-get override-expiry-block)))
  )
)

;; Get override request details
(define-read-only (get-override-request (request-id uint))
  (map-get? override-requests { request-id: request-id })
)

;; Private Functions

;; Calculate average sleep debt (simplified for demonstration)
(define-private (calculate-average-debt)
  (let
    (
      (total-users (var-get total-registered-users))
    )
    (if (> total-users u0)
      (/ (* THRESHOLD-MEDIUM u10) u10)
      u0
    )
  )
)

;; Determine circuit state based on average debt
(define-private (determine-circuit-state (avg-debt uint) (threshold uint))
  (if (>= avg-debt THRESHOLD-CRITICAL)
    STATE-CLOSED
    (if (>= avg-debt threshold)
      STATE-HALF-OPEN
      STATE-OPEN
    )
  )
)
