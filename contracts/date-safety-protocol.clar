;; Date Safety Protocol Contract
;; Real-time safety check-ins and emergency contact notification system

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u300))
(define-constant ERR-DATE-NOT-FOUND (err u301))
(define-constant ERR-INVALID-CHECK-IN (err u302))
(define-constant ERR-EMERGENCY-ACTIVE (err u303))
(define-constant ERR-NO-EMERGENCY-CONTACTS (err u304))
(define-constant ERR-CHECK-IN-OVERDUE (err u305))
(define-constant ERR-INVALID-CONTACT (err u306))
(define-constant ERR-DATE-ALREADY-ENDED (err u307))
(define-constant ERR-SAFETY-PLAN-REQUIRED (err u308))
(define-constant ERR-LOCATION-REQUIRED (err u309))

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant MAX-EMERGENCY-CONTACTS u5)
(define-constant CHECK-IN-INTERVAL u30) ;; 30 blocks ~ 5 minutes
(define-constant EMERGENCY-RESPONSE-TIME u144) ;; 24 hours in blocks
(define-constant OVERDUE-CHECK-IN-THRESHOLD u60) ;; 1 hour in blocks
(define-constant SAFETY-FEE u25000) ;; 0.025 STX in microSTX
(define-constant MAX-LOCATION-LENGTH u200)

;; Data structures
(define-map date-sessions
  { session-id: uint }
  {
    participant-one: principal,
    participant-two: principal,
    start-time: uint,
    planned-end-time: uint,
    actual-end-time: uint,
    location: (string-ascii 200),
    status: (string-ascii 20),
    last-check-in: uint,
    check-in-count: uint,
    emergency-level: uint
  }
)

(define-map emergency-contacts
  { user-id: principal, contact-id: uint }
  {
    contact-principal: principal,
    contact-name: (string-ascii 50),
    contact-type: (string-ascii 20),
    notification-method: (string-ascii 30),
    is-active: bool,
    trust-level: uint
  }
)

(define-map safety-plans
  { user-id: principal }
  {
    auto-check-in-enabled: bool,
    check-in-frequency: uint,
    emergency-keyword: (string-ascii 50),
    location-sharing-enabled: bool,
    panic-button-enabled: bool,
    auto-notify-contacts: bool
  }
)

(define-map check-in-records
  { check-in-id: uint }
  {
    session-id: uint,
    user-id: principal,
    timestamp: uint,
    status: (string-ascii 20),
    location-update: (string-ascii 200),
    safety-score: uint,
    message: (string-ascii 100)
  }
)

(define-map emergency-alerts
  { alert-id: uint }
  {
    session-id: uint,
    triggered-by: principal,
    alert-type: (string-ascii 30),
    timestamp: uint,
    location: (string-ascii 200),
    status: (string-ascii 20),
    response-time: uint,
    resolved-at: uint
  }
)

(define-map location-history
  { user-id: principal, timestamp: uint }
  {
    location: (string-ascii 200),
    session-id: uint,
    sharing-enabled: bool,
    accuracy-level: uint
  }
)

;; Data variables
(define-data-var next-session-id uint u1)
(define-data-var next-check-in-id uint u1)
(define-data-var next-alert-id uint u1)
(define-data-var total-sessions uint u0)
(define-data-var active-emergencies uint u0)
(define-data-var contract-balance uint u0)

;; Private functions
(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (get-current-block-height)
  stacks-block-height
)

(define-private (is-date-participant (session-id uint) (user principal))
  (match (map-get? date-sessions { session-id: session-id })
    session-data
    (or 
      (is-eq (get participant-one session-data) user)
      (is-eq (get participant-two session-data) user)
    )
    false
  )
)

(define-private (is-check-in-overdue (session-id uint))
  (match (map-get? date-sessions { session-id: session-id })
    session-data
    (let
      (
        (last-check (get last-check-in session-data))
        (current-time (get-current-block-height))
      )
      (> (- current-time last-check) OVERDUE-CHECK-IN-THRESHOLD)
    )
    true
  )
)

(define-private (calculate-safety-score (check-ins uint) (overdue-count uint) (emergency-level uint))
  (let
    (
      (base-score u100)
      (check-in-bonus (* check-ins u10))
      (overdue-penalty (* overdue-count u20))
      (emergency-penalty (* emergency-level u50))
    )
    (if (>= base-score (+ overdue-penalty emergency-penalty))
        (+ (- base-score overdue-penalty emergency-penalty) check-in-bonus)
        u0
    )
  )
)

(define-private (notify-emergency-contacts (user-id principal) (alert-type (string-ascii 30)))
  ;; In a real implementation, this would iterate through contacts
  ;; For now, we'll just increment the alert counter
  true
)

(define-private (has-active-safety-plan (user-id principal))
  (is-some (map-get? safety-plans { user-id: user-id }))
)

;; Public functions

;; Start a new date session
(define-public (start-date-session
  (partner principal)
  (planned-duration uint)
  (location (string-ascii 200)))
  (let
    (
      (caller tx-sender)
      (session-id (var-get next-session-id))
      (current-time (get-current-block-height))
    )
    (asserts! (not (is-eq caller partner)) ERR-NOT-AUTHORIZED)
    (asserts! (has-active-safety-plan caller) ERR-SAFETY-PLAN-REQUIRED)
    (asserts! (> (len location) u0) ERR-LOCATION-REQUIRED)
    
    ;; Pay safety fee
    (try! (stx-transfer? SAFETY-FEE caller (as-contract tx-sender)))
    
    ;; Create date session
    (map-set date-sessions
      { session-id: session-id }
      {
        participant-one: caller,
        participant-two: partner,
        start-time: current-time,
        planned-end-time: (+ current-time planned-duration),
        actual-end-time: u0,
        location: location,
        status: "active",
        last-check-in: current-time,
        check-in-count: u0,
        emergency-level: u0
      }
    )
    
    ;; Update contract state
    (var-set next-session-id (+ session-id u1))
    (var-set total-sessions (+ (var-get total-sessions) u1))
    (var-set contract-balance (+ (var-get contract-balance) SAFETY-FEE))
    
    (ok session-id)
  )
)

;; Perform safety check-in
(define-public (safety-check-in
  (session-id uint)
  (status (string-ascii 20))
  (location-update (string-ascii 200))
  (message (string-ascii 100)))
  (let
    (
      (caller tx-sender)
      (check-in-id (var-get next-check-in-id))
      (current-time (get-current-block-height))
    )
    (asserts! (is-date-participant session-id caller) ERR-NOT-AUTHORIZED)
    
    ;; Update date session
    (match (map-get? date-sessions { session-id: session-id })
      session-data
      (begin
        (asserts! (is-eq (get status session-data) "active") ERR-DATE-ALREADY-ENDED)
        
        (let
          (
            (new-check-in-count (+ (get check-in-count session-data) u1))
            (safety-score (calculate-safety-score new-check-in-count u0 (get emergency-level session-data)))
          )
          
          ;; Update session
          (map-set date-sessions
            { session-id: session-id }
            (merge session-data {
              last-check-in: current-time,
              check-in-count: new-check-in-count
            })
          )
          
          ;; Record check-in
          (map-set check-in-records
            { check-in-id: check-in-id }
            {
              session-id: session-id,
              user-id: caller,
              timestamp: current-time,
              status: status,
              location-update: location-update,
              safety-score: safety-score,
              message: message
            }
          )
          
          ;; Update location history
          (map-set location-history
            { user-id: caller, timestamp: current-time }
            {
              location: location-update,
              session-id: session-id,
              sharing-enabled: true,
              accuracy-level: u3
            }
          )
          
          (var-set next-check-in-id (+ check-in-id u1))
          (ok check-in-id)
        )
      )
      ERR-DATE-NOT-FOUND
    )
  )
)

;; Trigger emergency alert
(define-public (trigger-emergency
  (session-id uint)
  (alert-type (string-ascii 30))
  (location (string-ascii 200)))
  (let
    (
      (caller tx-sender)
      (alert-id (var-get next-alert-id))
      (current-time (get-current-block-height))
    )
    (asserts! (is-date-participant session-id caller) ERR-NOT-AUTHORIZED)
    
    ;; Create emergency alert
    (map-set emergency-alerts
      { alert-id: alert-id }
      {
        session-id: session-id,
        triggered-by: caller,
        alert-type: alert-type,
        timestamp: current-time,
        location: location,
        status: "active",
        response-time: u0,
        resolved-at: u0
      }
    )
    
    ;; Update session emergency level
    (match (map-get? date-sessions { session-id: session-id })
      session-data
      (map-set date-sessions
        { session-id: session-id }
        (merge session-data {
          emergency-level: (+ (get emergency-level session-data) u1),
          status: "emergency"
        })
      )
      false
    )
    
    ;; Notify emergency contacts
    (notify-emergency-contacts caller alert-type)
    
    ;; Update counters
    (var-set next-alert-id (+ alert-id u1))
    (var-set active-emergencies (+ (var-get active-emergencies) u1))
    
    (ok alert-id)
  )
)

;; End date session safely
(define-public (end-date-session (session-id uint) (final-location (string-ascii 200)))
  (let
    (
      (caller tx-sender)
      (current-time (get-current-block-height))
    )
    (asserts! (is-date-participant session-id caller) ERR-NOT-AUTHORIZED)
    
    (match (map-get? date-sessions { session-id: session-id })
      session-data
      (begin
        (asserts! (is-eq (get status session-data) "active") ERR-DATE-ALREADY-ENDED)
        
        ;; Update session
        (map-set date-sessions
          { session-id: session-id }
          (merge session-data {
            actual-end-time: current-time,
            status: "completed",
            location: final-location
          })
        )
        
        ;; Final check-in
        (safety-check-in session-id "safe" final-location "Date ended successfully")
      )
      ERR-DATE-NOT-FOUND
    )
  )
)

;; Set up safety plan
(define-public (setup-safety-plan
  (auto-check-in bool)
  (frequency uint)
  (emergency-keyword (string-ascii 50))
  (location-sharing bool)
  (panic-button bool))
  (let
    (
      (caller tx-sender)
    )
    (map-set safety-plans
      { user-id: caller }
      {
        auto-check-in-enabled: auto-check-in,
        check-in-frequency: frequency,
        emergency-keyword: emergency-keyword,
        location-sharing-enabled: location-sharing,
        panic-button-enabled: panic-button,
        auto-notify-contacts: true
      }
    )
    (ok true)
  )
)

;; Add emergency contact
(define-public (add-emergency-contact
  (contact-id uint)
  (contact-principal principal)
  (contact-name (string-ascii 50))
  (contact-type (string-ascii 20))
  (trust-level uint))
  (let
    (
      (caller tx-sender)
    )
    (asserts! (not (is-eq caller contact-principal)) ERR-INVALID-CONTACT)
    (asserts! (<= trust-level u5) ERR-INVALID-CONTACT)
    
    (map-set emergency-contacts
      { user-id: caller, contact-id: contact-id }
      {
        contact-principal: contact-principal,
        contact-name: contact-name,
        contact-type: contact-type,
        notification-method: "blockchain",
        is-active: true,
        trust-level: trust-level
      }
    )
    (ok true)
  )
)

;; Read-only functions

;; Get date session information
(define-read-only (get-date-session (session-id uint))
  (map-get? date-sessions { session-id: session-id })
)

;; Get user's safety plan
(define-read-only (get-safety-plan (user-id principal))
  (map-get? safety-plans { user-id: user-id })
)

;; Get emergency alert details
(define-read-only (get-emergency-alert (alert-id uint))
  (map-get? emergency-alerts { alert-id: alert-id })
)

;; Check if session needs check-in
(define-read-only (needs-check-in (session-id uint))
  (is-check-in-overdue session-id)
)

;; Get user's emergency contacts
(define-read-only (get-emergency-contact (user-id principal) (contact-id uint))
  (map-get? emergency-contacts { user-id: user-id, contact-id: contact-id })
)

;; Get recent check-in record
(define-read-only (get-check-in-record (check-in-id uint))
  (map-get? check-in-records { check-in-id: check-in-id })
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-sessions: (var-get total-sessions),
    active-emergencies: (var-get active-emergencies),
    total-check-ins: (var-get next-check-in-id),
    total-alerts: (var-get next-alert-id),
    contract-balance: (var-get contract-balance)
  }
)

;; Get location history for user (privacy-controlled)
(define-read-only (get-user-location-history (user-id principal) (requester principal))
  (if (or (is-eq user-id requester) (is-contract-owner))
    (ok user-id) ;; In real implementation, would return filtered location data
    ERR-NOT-AUTHORIZED
  )
)

;; title: date-safety-protocol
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

