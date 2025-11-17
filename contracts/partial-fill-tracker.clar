;; Pharmacy Partial Fill Prescription Tracking Contract
;; Manages controlled substance prescriptions with partial dispensing capability
;; Ensures regulatory compliance and maintains immutable audit trail

;; Data Maps for Prescription Storage
(define-map prescriptions
  { prescription-id: uint }
  {
    patient-id: principal,
    medication-name: (string-ascii 50),
    original-quantity: uint,
    remaining-quantity: uint,
    pharmacist-id: principal,
    created-block: uint,
    completion-deadline: uint,
    status: (string-ascii 20),
    created-timestamp: uint
  }
)

;; Data Map for Partial Fill History
(define-map partial-fills
  { prescription-id: uint, fill-sequence: uint }
  {
    quantity-dispensed: uint,
    pharmacist-id: principal,
    dispensing-timestamp: uint,
    dispensing-block: uint,
    notes: (string-ascii 100)
  }
)

;; Data Map for Prescription Fill Counter
(define-map fill-counter
  { prescription-id: uint }
  { count: uint }
)

;; Data Map for Pharmacist Authorization
(define-map authorized-pharmacists
  { pharmacist-id: principal }
  { is-authorized: bool }
)

;; Constants
(define-constant contract-owner tx-sender)
(define-constant PRESCRIPTION-ACTIVE "ACTIVE")
(define-constant PRESCRIPTION-COMPLETED "COMPLETED")
(define-constant PRESCRIPTION-EXPIRED "EXPIRED")
(define-constant PRESCRIPTION-CANCELLED "CANCELLED")
(define-constant MAX-PARTIAL-FILLS u5)
(define-constant MAX-PRESCRIPTION-ID u999999)
(define-constant DAYS-UNTIL-EXPIRY u365)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-INVALID-QUANTITY (err u101))
(define-constant ERR-PRESCRIPTION-NOT-FOUND (err u102))
(define-constant ERR-INSUFFICIENT-REMAINING (err u103))
(define-constant ERR-PRESCRIPTION-INACTIVE (err u104))
(define-constant ERR-NOT-AUTHORIZED-PHARMACIST (err u105))
(define-constant ERR-PRESCRIPTION-EXPIRED (err u106))

;; Authorization Management Functions

;; Authorize a pharmacist to perform prescription operations
(define-public (authorize-pharmacist (pharmacist principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) ERR-UNAUTHORIZED)
    (ok (map-set authorized-pharmacists
      { pharmacist-id: pharmacist }
      { is-authorized: true }))
  )
)

;; Revoke pharmacist authorization
(define-public (revoke-pharmacist (pharmacist principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) ERR-UNAUTHORIZED)
    (ok (map-set authorized-pharmacists
      { pharmacist-id: pharmacist }
      { is-authorized: false }))
  )
)

;; Check if pharmacist is authorized
(define-private (is-authorized-pharmacist (pharmacist principal))
  (default-to false (get is-authorized (map-get? authorized-pharmacists { pharmacist-id: pharmacist })))
)

;; Prescription Management Functions

;; Create a new prescription
(define-public (create-prescription 
  (prescription-id uint)
  (patient-id principal)
  (medication-name (string-ascii 50))
  (original-quantity uint))
  (begin
    (asserts! (is-authorized-pharmacist tx-sender) ERR-NOT-AUTHORIZED-PHARMACIST)
    (asserts! (> original-quantity u0) ERR-INVALID-QUANTITY)
    (asserts! (<= prescription-id MAX-PRESCRIPTION-ID) ERR-INVALID-QUANTITY)
    (asserts! (is-none (map-get? prescriptions { prescription-id: prescription-id })) ERR-INVALID-QUANTITY)
    (ok (begin
      (map-set prescriptions
        { prescription-id: prescription-id }
        {
          patient-id: patient-id,
          medication-name: medication-name,
          original-quantity: original-quantity,
          remaining-quantity: original-quantity,
          pharmacist-id: tx-sender,
          created-block: block-height,
          completion-deadline: (+ block-height DAYS-UNTIL-EXPIRY),
          status: PRESCRIPTION-ACTIVE,
          created-timestamp: block-height
        }
      )
      (map-set fill-counter
        { prescription-id: prescription-id }
        { count: u0 }
      )
      prescription-id
    ))
  )
)

;; Record a partial fill
(define-public (partial-fill 
  (prescription-id uint)
  (quantity-to-dispense uint)
  (notes (string-ascii 100)))
  (let (
    (current-fill-count (default-to u0 (get count (map-get? fill-counter { prescription-id: prescription-id }))))
    (prescription (unwrap! (map-get? prescriptions { prescription-id: prescription-id }) ERR-PRESCRIPTION-NOT-FOUND))
  )
    (begin
      (asserts! (is-authorized-pharmacist tx-sender) ERR-NOT-AUTHORIZED-PHARMACIST)
      (asserts! (> quantity-to-dispense u0) ERR-INVALID-QUANTITY)
      (asserts! (<= quantity-to-dispense (get remaining-quantity prescription)) ERR-INSUFFICIENT-REMAINING)
      (asserts! (is-eq (get status prescription) PRESCRIPTION-ACTIVE) ERR-PRESCRIPTION-INACTIVE)
      (asserts! (< block-height (get completion-deadline prescription)) ERR-PRESCRIPTION-EXPIRED)
      (asserts! (< current-fill-count MAX-PARTIAL-FILLS) ERR-INVALID-QUANTITY)
      
      (ok (begin
        ;; Record the partial fill
        (map-set partial-fills
          { prescription-id: prescription-id, fill-sequence: (+ current-fill-count u1) }
          {
            quantity-dispensed: quantity-to-dispense,
            pharmacist-id: tx-sender,
            dispensing-timestamp: block-height,
            dispensing-block: block-height,
            notes: notes
          }
        )
        
        ;; Update prescription with new remaining quantity
        (map-set prescriptions
          { prescription-id: prescription-id }
          (merge prescription {
            remaining-quantity: (- (get remaining-quantity prescription) quantity-to-dispense)
          })
        )
        
        ;; Increment fill counter
        (map-set fill-counter
          { prescription-id: prescription-id }
          { count: (+ current-fill-count u1) }
        )
        
        quantity-to-dispense
      ))
    )
  )
)

;; Complete a prescription
(define-public (complete-prescription (prescription-id uint))
  (let (
    (prescription (unwrap! (map-get? prescriptions { prescription-id: prescription-id }) ERR-PRESCRIPTION-NOT-FOUND))
  )
    (begin
      (asserts! (is-authorized-pharmacist tx-sender) ERR-NOT-AUTHORIZED-PHARMACIST)
      (asserts! (is-eq (get status prescription) PRESCRIPTION-ACTIVE) ERR-PRESCRIPTION-INACTIVE)
      (ok (map-set prescriptions
        { prescription-id: prescription-id }
        (merge prescription {
          status: PRESCRIPTION-COMPLETED,
          remaining-quantity: u0
        })
      ))
    )
  )
)

;; Cancel a prescription
(define-public (cancel-prescription (prescription-id uint) (reason (string-ascii 50)))
  (let (
    (prescription (unwrap! (map-get? prescriptions { prescription-id: prescription-id }) ERR-PRESCRIPTION-NOT-FOUND))
  )
    (begin
      (asserts! (is-eq tx-sender contract-owner) ERR-UNAUTHORIZED)
      (asserts! (is-eq (get status prescription) PRESCRIPTION-ACTIVE) ERR-PRESCRIPTION-INACTIVE)
      (ok (map-set prescriptions
        { prescription-id: prescription-id }
        (merge prescription {
          status: PRESCRIPTION-CANCELLED
        })
      ))
    )
  )
)

;; Query Functions

;; Get prescription details
(define-read-only (get-prescription (prescription-id uint))
  (map-get? prescriptions { prescription-id: prescription-id })
)

;; Get remaining quantity for a prescription
(define-read-only (get-remaining-quantity (prescription-id uint))
  (default-to u0 (get remaining-quantity (map-get? prescriptions { prescription-id: prescription-id })))
)

;; Get partial fill history
(define-read-only (get-partial-fill (prescription-id uint) (fill-sequence uint))
  (map-get? partial-fills { prescription-id: prescription-id, fill-sequence: fill-sequence })
)

;; Get prescription status
(define-read-only (get-prescription-status (prescription-id uint))
  (default-to PRESCRIPTION-EXPIRED (get status (map-get? prescriptions { prescription-id: prescription-id })))
)

;; Get total fills for prescription
(define-read-only (get-total-fills (prescription-id uint))
  (default-to u0 (get count (map-get? fill-counter { prescription-id: prescription-id })))
)

;; Check if prescription is expired
(define-read-only (is-prescription-expired (prescription-id uint))
  (let (
    (prescription (map-get? prescriptions { prescription-id: prescription-id }))
  )
    (if (is-some prescription)
      (>= block-height (get completion-deadline (unwrap-panic prescription)))
      true
    )
  )
)

;; Get pharmacist authorization status
(define-read-only (is-pharmacist-authorized (pharmacist principal))
  (default-to false (get is-authorized (map-get? authorized-pharmacists { pharmacist-id: pharmacist })))
)
