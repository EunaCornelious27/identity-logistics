;; title: logistics-oracle
;; version: 1.0.0
;; summary: Feeds and aggregates off-chain data for logistics
;; description: Oracle system for logistics data feeds with multi-source aggregation

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-oracle-not-found (err u102))
(define-constant err-shipment-not-found (err u103))
(define-constant err-already-oracle (err u104))
(define-constant err-invalid-data (err u105))
(define-constant err-insufficient-reports (err u106))

(define-constant min-oracle-stake u1000000)
(define-constant min-consensus-count u2)

;; data vars
(define-data-var shipment-nonce uint u0)
(define-data-var total-oracles uint u0)
(define-data-var total-shipments uint u0)
(define-data-var protocol-paused bool false)

;; data maps
(define-map oracles
  { oracle: principal }
  {
    active: bool,
    stake: uint,
    registered-at: uint,
    reports-submitted: uint,
    reputation: uint
  }
)

(define-map shipments
  { shipment-id: uint }
  {
    shipper: principal,
    recipient: principal,
    created-at: uint,
    status: (string-ascii 20),
    report-count: uint,
    confirmed: bool
  }
)

(define-map shipment-reports
  { shipment-id: uint, oracle: principal }
  {
    status: (string-ascii 20),
    location: (string-ascii 50),
    timestamp: uint,
    confidence: uint
  }
)

(define-map shipment-consensus
  { shipment-id: uint, status: (string-ascii 20) }
  { count: uint }
)

(define-map oracle-permissions
  { oracle: principal, permission: (string-ascii 20) }
  { granted: bool }
)

;; private functions
(define-private (is-oracle (user principal))
  (match (map-get? oracles { oracle: user })
    oracle-info (get active oracle-info)
    false
  )
)

(define-private (update-consensus (shipment-id uint) (status (string-ascii 20)))
  (let
    (
      (current-count (default-to u0 (get count (map-get? shipment-consensus { shipment-id: shipment-id, status: status }))))
    )
    (map-set shipment-consensus
      { shipment-id: shipment-id, status: status }
      { count: (+ current-count u1) }
    )
    (>= (+ current-count u1) min-consensus-count)
  )
)

;; public functions
(define-public (register-oracle (stake uint))
  (begin
    (asserts! (>= stake min-oracle-stake) err-invalid-data)
    (asserts! (not (is-oracle tx-sender)) err-already-oracle)
    (asserts! (not (var-get protocol-paused)) (err u107))
    
    (try! (stx-transfer? stake tx-sender (as-contract tx-sender)))
    
    (map-set oracles
      { oracle: tx-sender }
      {
        active: true,
        stake: stake,
        registered-at: stacks-block-height,
        reports-submitted: u0,
        reputation: u100
      }
    )
    
    (var-set total-oracles (+ (var-get total-oracles) u1))
    (ok true)
  )
)

(define-public (create-shipment (recipient principal))
  (let
    (
      (shipment-id (var-get shipment-nonce))
    )
    (asserts! (not (var-get protocol-paused)) (err u107))
    
    (map-set shipments
      { shipment-id: shipment-id }
      {
        shipper: tx-sender,
        recipient: recipient,
        created-at: stacks-block-height,
        status: "pending",
        report-count: u0,
        confirmed: false
      }
    )
    
    (var-set shipment-nonce (+ shipment-id u1))
    (var-set total-shipments (+ (var-get total-shipments) u1))
    
    (ok shipment-id)
  )
)

(define-public (submit-report 
    (shipment-id uint)
    (status (string-ascii 20))
    (location (string-ascii 50))
    (confidence uint)
  )
  (let
    (
      (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) err-shipment-not-found))
      (oracle-info (unwrap! (map-get? oracles { oracle: tx-sender }) err-oracle-not-found))
    )
    (asserts! (get active oracle-info) err-not-authorized)
    (asserts! (<= confidence u100) err-invalid-data)
    
    (map-set shipment-reports
      { shipment-id: shipment-id, oracle: tx-sender }
      {
        status: status,
        location: location,
        timestamp: stacks-block-height,
        confidence: confidence
      }
    )
    
    (let
      (
        (reached-consensus (update-consensus shipment-id status))
      )
      (if reached-consensus
        (map-set shipments
          { shipment-id: shipment-id }
          (merge shipment { 
            status: status, 
            confirmed: true,
            report-count: (+ (get report-count shipment) u1)
          })
        )
        (map-set shipments
          { shipment-id: shipment-id }
          (merge shipment { report-count: (+ (get report-count shipment) u1) })
        )
      )
    )
    
    (map-set oracles
      { oracle: tx-sender }
      (merge oracle-info { 
        reports-submitted: (+ (get reports-submitted oracle-info) u1),
        reputation: (+ (get reputation oracle-info) u10)
      })
    )
    
    (ok true)
  )
)

(define-public (deactivate-oracle (oracle principal))
  (let
    (
      (oracle-info (unwrap! (map-get? oracles { oracle: oracle }) err-oracle-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set oracles
      { oracle: oracle }
      (merge oracle-info { active: false })
    )
    
    (ok true)
  )
)

(define-public (grant-permission (oracle principal) (permission (string-ascii 20)))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set oracle-permissions
      { oracle: oracle, permission: permission }
      { granted: true }
    )
    
    (ok true)
  )
)

(define-public (toggle-protocol-pause)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set protocol-paused (not (var-get protocol-paused)))
    (ok true)
  )
)

;; read only functions
(define-read-only (get-oracle (oracle principal))
  (map-get? oracles { oracle: oracle })
)

(define-read-only (get-shipment (shipment-id uint))
  (map-get? shipments { shipment-id: shipment-id })
)

(define-read-only (get-shipment-report (shipment-id uint) (oracle principal))
  (map-get? shipment-reports { shipment-id: shipment-id, oracle: oracle })
)

(define-read-only (get-consensus-count (shipment-id uint) (status (string-ascii 20)))
  (default-to u0 (get count (map-get? shipment-consensus { shipment-id: shipment-id, status: status })))
)

(define-read-only (get-total-oracles)
  (var-get total-oracles)
)

(define-read-only (get-total-shipments)
  (var-get total-shipments)
)

(define-read-only (is-protocol-paused)
  (var-get protocol-paused)
)

(define-read-only (check-oracle (user principal))
  (is-oracle user)
)

(define-read-only (check-permission (oracle principal) (permission (string-ascii 20)))
  (default-to false (get granted (map-get? oracle-permissions { oracle: oracle, permission: permission })))
)
