;; Relationship History Attestation Contract
;; Consensual relationship history sharing with ex-partner verification system

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-RELATIONSHIP-NOT-FOUND (err u201))
(define-constant ERR-INVALID-ATTESTATION (err u202))
(define-constant ERR-ALREADY-EXISTS (err u203))
(define-constant ERR-CONSENT-REQUIRED (err u204))
(define-constant ERR-ATTESTATION-EXPIRED (err u205))
(define-constant ERR-INVALID-PARTICIPANT (err u206))
(define-constant ERR-SELF-ATTESTATION (err u207))
(define-constant ERR-DISPUTE-PENDING (err u208))
(define-constant ERR-INVALID-RATING (err u209))

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ATTESTATION-VALIDITY-PERIOD u26280) ;; 6 months in blocks
(define-constant MAX-ATTESTATION-LENGTH u500)
(define-constant MIN-RELATIONSHIP-DURATION u4380) ;; 1 month in blocks
(define-constant ATTESTATION-FEE u50000) ;; 0.05 STX in microSTX
(define-constant DISPUTE-RESOLUTION-PERIOD u4380) ;; 1 month for disputes

;; Data structures
(define-map relationships
  { relationship-id: uint }
  {
    participant-one: principal,
    participant-two: principal,
    start-date: uint,
    end-date: uint,
    relationship-type: (string-ascii 20),
    status: (string-ascii 20),
    created-by: principal
  }
)

(define-map attestations
  { attestation-id: uint }
  {
    relationship-id: uint,
    attester: principal,
    subject: principal,
    content: (string-ascii 500),
    rating: uint, ;; 1-5 scale
    attestation-type: (string-ascii 30),
    timestamp: uint,
    is-verified: bool,
    consent-given: bool
  }
)

(define-map consent-records
  { user-id: principal, relationship-id: uint }
  {
    consent-given: bool,
    consent-timestamp: uint,
    can-be-attested: bool,
    allow-public-view: bool
  }
)

(define-map user-relationship-settings
  { user-id: principal }
  {
    allow-attestations: bool,
    require-mutual-consent: bool,
    min-relationship-duration: uint,
    privacy-level: uint,
    auto-consent-trusted: bool
  }
)

(define-map relationship-disputes
  { dispute-id: uint }
  {
    relationship-id: uint,
    disputant: principal,
    reason: (string-ascii 200),
    status: (string-ascii 20),
    created-at: uint,
    resolved-at: uint
  }
)

(define-map trusted-attestors
  { user-id: principal, attestor-id: principal }
  {
    is-trusted: bool,
    trust-level: uint,
    added-at: uint
  }
)

;; Data variables
(define-data-var next-relationship-id uint u1)
(define-data-var next-attestation-id uint u1)
(define-data-var next-dispute-id uint u1)
(define-data-var total-attestations uint u0)
(define-data-var contract-balance uint u0)

;; Private functions
(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (get-current-block-height)
  stacks-block-height
)

(define-private (is-attestation-valid (timestamp uint))
  (< (- (get-current-block-height) timestamp) ATTESTATION-VALIDITY-PERIOD)
)

(define-private (is-valid-rating (rating uint))
  (and (>= rating u1) (<= rating u5))
)

(define-private (is-relationship-participant (relationship-id uint) (user principal))
  (match (map-get? relationships { relationship-id: relationship-id })
    relationship-data
    (or 
      (is-eq (get participant-one relationship-data) user)
      (is-eq (get participant-two relationship-data) user)
    )
    false
  )
)

(define-private (has-consent (user-id principal) (relationship-id uint))
  (match (map-get? consent-records { user-id: user-id, relationship-id: relationship-id })
    consent-data (get consent-given consent-data)
    false
  )
)

(define-private (is-trusted-attestor (user-id principal) (attestor-id principal))
  (match (map-get? trusted-attestors { user-id: user-id, attestor-id: attestor-id })
    trust-data (get is-trusted trust-data)
    false
  )
)

(define-private (calculate-relationship-duration (start-date uint) (end-date uint))
  (if (> end-date start-date)
    (- end-date start-date)
    u0
  )
)

;; Public functions

;; Create a new relationship record
(define-public (create-relationship
  (participant-two principal)
  (start-date uint)
  (end-date uint)
  (relationship-type (string-ascii 20)))
  (let
    (
      (caller tx-sender)
      (relationship-id (var-get next-relationship-id))
      (duration (calculate-relationship-duration start-date end-date))
    )
    (asserts! (not (is-eq caller participant-two)) ERR-SELF-ATTESTATION)
    (asserts! (>= duration MIN-RELATIONSHIP-DURATION) ERR-INVALID-ATTESTATION)
    (asserts! (<= end-date (get-current-block-height)) ERR-INVALID-ATTESTATION)
    
    ;; Create relationship record
    (map-set relationships
      { relationship-id: relationship-id }
      {
        participant-one: caller,
        participant-two: participant-two,
        start-date: start-date,
        end-date: end-date,
        relationship-type: relationship-type,
        status: "pending-confirmation",
        created-by: caller
      }
    )
    
    ;; Auto-consent for the creator
    (map-set consent-records
      { user-id: caller, relationship-id: relationship-id }
      {
        consent-given: true,
        consent-timestamp: (get-current-block-height),
        can-be-attested: true,
        allow-public-view: false
      }
    )
    
    ;; Increment relationship ID
    (var-set next-relationship-id (+ relationship-id u1))
    
    (ok relationship-id)
  )
)

;; Confirm participation in a relationship
(define-public (confirm-relationship (relationship-id uint) (give-consent bool))
  (let
    (
      (caller tx-sender)
    )
    (asserts! (is-relationship-participant relationship-id caller) ERR-NOT-AUTHORIZED)
    
    ;; Update relationship status
    (match (map-get? relationships { relationship-id: relationship-id })
      relationship-data
      (begin
        (map-set relationships
          { relationship-id: relationship-id }
          (merge relationship-data { status: "confirmed" })
        )
        
        ;; Set consent for the confirming participant
        (map-set consent-records
          { user-id: caller, relationship-id: relationship-id }
          {
            consent-given: give-consent,
            consent-timestamp: (get-current-block-height),
            can-be-attested: give-consent,
            allow-public-view: false
          }
        )
        
        (ok true)
      )
      ERR-RELATIONSHIP-NOT-FOUND
    )
  )
)

;; Create an attestation about a past relationship
(define-public (create-attestation
  (relationship-id uint)
  (subject principal)
  (content (string-ascii 500))
  (rating uint)
  (attestation-type (string-ascii 30)))
  (let
    (
      (caller tx-sender)
      (attestation-id (var-get next-attestation-id))
    )
    (asserts! (is-valid-rating rating) ERR-INVALID-RATING)
    (asserts! (not (is-eq caller subject)) ERR-SELF-ATTESTATION)
    (asserts! (is-relationship-participant relationship-id caller) ERR-NOT-AUTHORIZED)
    (asserts! (is-relationship-participant relationship-id subject) ERR-INVALID-PARTICIPANT)
    (asserts! (has-consent subject relationship-id) ERR-CONSENT-REQUIRED)
    
    ;; Pay attestation fee
    (try! (stx-transfer? ATTESTATION-FEE caller (as-contract tx-sender)))
    
    ;; Create attestation
    (map-set attestations
      { attestation-id: attestation-id }
      {
        relationship-id: relationship-id,
        attester: caller,
        subject: subject,
        content: content,
        rating: rating,
        attestation-type: attestation-type,
        timestamp: (get-current-block-height),
        is-verified: false,
        consent-given: true
      }
    )
    
    ;; Update counters
    (var-set next-attestation-id (+ attestation-id u1))
    (var-set total-attestations (+ (var-get total-attestations) u1))
    (var-set contract-balance (+ (var-get contract-balance) ATTESTATION-FEE))
    
    (ok attestation-id)
  )
)

;; Set relationship privacy preferences
(define-public (set-relationship-preferences
  (allow-attestations bool)
  (require-mutual-consent bool)
  (min-duration uint)
  (privacy-level uint))
  (let
    (
      (caller tx-sender)
    )
    (map-set user-relationship-settings
      { user-id: caller }
      {
        allow-attestations: allow-attestations,
        require-mutual-consent: require-mutual-consent,
        min-relationship-duration: min-duration,
        privacy-level: privacy-level,
        auto-consent-trusted: false
      }
    )
    (ok true)
  )
)

;; Add trusted attestor
(define-public (add-trusted-attestor (attestor-id principal) (trust-level uint))
  (let
    (
      (caller tx-sender)
    )
    (asserts! (not (is-eq caller attestor-id)) ERR-SELF-ATTESTATION)
    (asserts! (<= trust-level u5) ERR-INVALID-RATING)
    
    (map-set trusted-attestors
      { user-id: caller, attestor-id: attestor-id }
      {
        is-trusted: true,
        trust-level: trust-level,
        added-at: (get-current-block-height)
      }
    )
    (ok true)
  )
)

;; File a dispute about an attestation
(define-public (file-dispute (relationship-id uint) (reason (string-ascii 200)))
  (let
    (
      (caller tx-sender)
      (dispute-id (var-get next-dispute-id))
    )
    (asserts! (is-relationship-participant relationship-id caller) ERR-NOT-AUTHORIZED)
    
    (map-set relationship-disputes
      { dispute-id: dispute-id }
      {
        relationship-id: relationship-id,
        disputant: caller,
        reason: reason,
        status: "pending",
        created-at: (get-current-block-height),
        resolved-at: u0
      }
    )
    
    (var-set next-dispute-id (+ dispute-id u1))
    (ok dispute-id)
  )
)

;; Read-only functions

;; Get relationship information
(define-read-only (get-relationship (relationship-id uint))
  (map-get? relationships { relationship-id: relationship-id })
)

;; Get attestation (with privacy checks)
(define-read-only (get-attestation (attestation-id uint) (requester principal))
  (match (map-get? attestations { attestation-id: attestation-id })
    attestation-data
    (let
      (
        (subject (get subject attestation-data))
        (relationship-id (get relationship-id attestation-data))
      )
      (if (or 
          (is-eq requester subject)
          (is-eq requester (get attester attestation-data))
          (has-consent subject relationship-id))
        (ok attestation-data)
        ERR-NOT-AUTHORIZED
      )
    )
    ERR-RELATIONSHIP-NOT-FOUND
  )
)

;; Get user's attestation summary
(define-read-only (get-user-attestation-summary (user-id principal))
  (let
    (
      (total-count (var-get total-attestations))
    )
    ;; This is a simplified version - in practice, you'd iterate through attestations
    (ok {
      total-received: u0, ;; Would be calculated by iterating
      average-rating: u0, ;; Would be calculated
      last-updated: (get-current-block-height)
    })
  )
)

;; Check if user allows attestations
(define-read-only (can-create-attestation (user-id principal) (attestor principal))
  (match (map-get? user-relationship-settings { user-id: user-id })
    settings
    (and
      (get allow-attestations settings)
      (or
        (not (get require-mutual-consent settings))
        (is-trusted-attestor user-id attestor)
      )
    )
    true ;; Default to allowing if no settings
  )
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-relationships: (var-get next-relationship-id),
    total-attestations: (var-get total-attestations),
    total-disputes: (var-get next-dispute-id),
    contract-balance: (var-get contract-balance)
  }
)

;; Get dispute information
(define-read-only (get-dispute (dispute-id uint))
  (map-get? relationship-disputes { dispute-id: dispute-id })
)

;; title: relationship-history-attestation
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

