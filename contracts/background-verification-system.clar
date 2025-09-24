;; Background Verification System
;; Privacy-preserving background checks with criminal record and identity verification

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-USER-NOT-FOUND (err u101))
(define-constant ERR-INVALID-VERIFICATION (err u102))
(define-constant ERR-ALREADY-VERIFIED (err u103))
(define-constant ERR-VERIFICATION-EXPIRED (err u104))
(define-constant ERR-INVALID-VERIFIER (err u105))
(define-constant ERR-INSUFFICIENT-STAKE (err u106))
(define-constant ERR-VERIFICATION-PENDING (err u107))

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant VERIFICATION-VALIDITY-PERIOD u52560) ;; 1 year in blocks (assuming 10 min blocks)
(define-constant MINIMUM-VERIFIER-STAKE u1000000) ;; 1 STX in microSTX
(define-constant VERIFICATION-FEE u100000) ;; 0.1 STX in microSTX

;; Data structures
(define-map users
  { user-id: principal }
  {
    identity-verified: bool,
    criminal-background-clean: bool,
    verification-timestamp: uint,
    verification-score: uint,
    verifier: principal,
    stake-locked: uint
  }
)

(define-map verifiers
  { verifier-id: principal }
  {
    is-active: bool,
    verification-count: uint,
    reputation-score: uint,
    stake-amount: uint,
    registration-block: uint
  }
)

(define-map verification-requests
  { request-id: uint }
  {
    requester: principal,
    verifier: principal,
    request-type: (string-ascii 50),
    status: (string-ascii 20),
    created-at: uint,
    fee-paid: uint
  }
)

(define-map user-privacy-settings
  { user-id: principal }
  {
    share-identity-status: bool,
    share-background-status: bool,
    allow-verification-requests: bool,
    privacy-level: uint
  }
)

;; Data variables
(define-data-var next-request-id uint u1)
(define-data-var total-verifications uint u0)
(define-data-var contract-balance uint u0)

;; Private functions
(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-valid-verifier (verifier principal))
  (match (map-get? verifiers { verifier-id: verifier })
    verifier-data (get is-active verifier-data)
    false
  )
)

(define-private (get-current-block-height)
  stacks-block-height
)

(define-private (is-verification-valid (verification-timestamp uint))
  (< (- (get-current-block-height) verification-timestamp) VERIFICATION-VALIDITY-PERIOD)
)

(define-private (calculate-verification-score (identity-clean bool) (background-clean bool))
  (+ 
    (if identity-clean u50 u0)
    (if background-clean u50 u0)
  )
)

(define-private (update-verifier-reputation (verifier principal) (success bool))
  (match (map-get? verifiers { verifier-id: verifier })
    verifier-data
    (let
      (
        (current-score (get reputation-score verifier-data))
        (new-score (if success (+ current-score u10) (- current-score u5)))
        (verification-count (+ (get verification-count verifier-data) u1))
      )
      (map-set verifiers
        { verifier-id: verifier }
        (merge verifier-data {
          reputation-score: new-score,
          verification-count: verification-count
        })
      )
      true
    )
    false
  )
)

;; Public functions

;; Register as a verifier
(define-public (register-verifier)
  (let
    (
      (caller tx-sender)
      (stake-amount (stx-get-balance caller))
    )
    (asserts! (>= stake-amount MINIMUM-VERIFIER-STAKE) ERR-INSUFFICIENT-STAKE)
    (asserts! (is-none (map-get? verifiers { verifier-id: caller })) ERR-ALREADY-VERIFIED)
    
    ;; Lock the stake
    (try! (stx-transfer? MINIMUM-VERIFIER-STAKE caller (as-contract tx-sender)))
    
    (map-set verifiers
      { verifier-id: caller }
      {
        is-active: true,
        verification-count: u0,
        reputation-score: u100,
        stake-amount: MINIMUM-VERIFIER-STAKE,
        registration-block: (get-current-block-height)
      }
    )
    (ok true)
  )
)

;; Submit verification result
(define-public (submit-verification 
  (user-id principal) 
  (identity-verified bool) 
  (background-clean bool)
  (request-id uint))
  (let
    (
      (caller tx-sender)
      (verification-score (calculate-verification-score identity-verified background-clean))
    )
    (asserts! (is-valid-verifier caller) ERR-INVALID-VERIFIER)
    
    ;; Verify the request exists and is assigned to this verifier
    (match (map-get? verification-requests { request-id: request-id })
      request-data
      (begin
        (asserts! (is-eq (get verifier request-data) caller) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status request-data) "pending") ERR-INVALID-VERIFICATION)
        
        ;; Update verification request status
        (map-set verification-requests
          { request-id: request-id }
          (merge request-data { status: "completed" })
        )
        
        ;; Store user verification data
        (map-set users
          { user-id: user-id }
          {
            identity-verified: identity-verified,
            criminal-background-clean: background-clean,
            verification-timestamp: (get-current-block-height),
            verification-score: verification-score,
            verifier: caller,
            stake-locked: u0
          }
        )
        
        ;; Update verifier reputation
        (update-verifier-reputation caller true)
        
        ;; Update total verifications
        (var-set total-verifications (+ (var-get total-verifications) u1))
        
        (ok true)
      )
      ERR-USER-NOT-FOUND
    )
  )
)

;; Request background verification
(define-public (request-verification (verification-type (string-ascii 50)))
  (let
    (
      (caller tx-sender)
      (request-id (var-get next-request-id))
    )
    ;; Pay verification fee
    (try! (stx-transfer? VERIFICATION-FEE caller (as-contract tx-sender)))
    
    ;; Create verification request
    (map-set verification-requests
      { request-id: request-id }
      {
        requester: caller,
        verifier: CONTRACT-OWNER, ;; Will be assigned to available verifier
        request-type: verification-type,
        status: "pending",
        created-at: (get-current-block-height),
        fee-paid: VERIFICATION-FEE
      }
    )
    
    ;; Increment request ID
    (var-set next-request-id (+ request-id u1))
    
    ;; Update contract balance
    (var-set contract-balance (+ (var-get contract-balance) VERIFICATION-FEE))
    
    (ok request-id)
  )
)

;; Set privacy preferences
(define-public (set-privacy-preferences
  (share-identity bool)
  (share-background bool)
  (allow-requests bool)
  (privacy-level uint))
  (let
    (
      (caller tx-sender)
    )
    (map-set user-privacy-settings
      { user-id: caller }
      {
        share-identity-status: share-identity,
        share-background-status: share-background,
        allow-verification-requests: allow-requests,
        privacy-level: privacy-level
      }
    )
    (ok true)
  )
)

;; Check if user allows verification sharing
(define-read-only (can-share-verification (user-id principal) (verification-type (string-ascii 20)))
  (match (map-get? user-privacy-settings { user-id: user-id })
    privacy-settings
    (if (is-eq verification-type "identity")
        (get share-identity-status privacy-settings)
        (get share-background-status privacy-settings)
    )
    false ;; Default to false if no privacy settings
  )
)

;; Get user verification status (privacy-aware)
(define-read-only (get-user-verification-status (user-id principal))
  (match (map-get? users { user-id: user-id })
    user-data
    (let
      (
        (can-share-identity (can-share-verification user-id "identity"))
        (can-share-background (can-share-verification user-id "background"))
        (is-valid (is-verification-valid (get verification-timestamp user-data)))
      )
      (if is-valid
        (ok {
          identity-verified: (if can-share-identity (get identity-verified user-data) false),
          background-clean: (if can-share-background (get criminal-background-clean user-data) false),
          verification-score: (get verification-score user-data),
          last-updated: (get verification-timestamp user-data)
        })
        ERR-VERIFICATION-EXPIRED
      )
    )
    ERR-USER-NOT-FOUND
  )
)

;; Get verification request details
(define-read-only (get-verification-request (request-id uint))
  (map-get? verification-requests { request-id: request-id })
)

;; Get verifier information
(define-read-only (get-verifier-info (verifier-id principal))
  (map-get? verifiers { verifier-id: verifier-id })
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-verifications: (var-get total-verifications),
    contract-balance: (var-get contract-balance),
    next-request-id: (var-get next-request-id)
  }
)

;; title: background-verification-system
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

