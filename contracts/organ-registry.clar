;; Organ Registry Smart Contract
;; Manages patient waitlists, medical profiles, and organ allocation transparency
;; Ensures fair, ethical, and medically sound organ distribution

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-ALREADY-REGISTERED (err u101))
(define-constant ERR-NOT-FOUND (err u102))
(define-constant ERR-INVALID-ORGAN-TYPE (err u103))
(define-constant ERR-INVALID-BLOOD-TYPE (err u104))
(define-constant ERR-INVALID-URGENCY (err u105))
(define-constant ERR-NOT-MEDICAL-CENTER (err u106))
(define-constant ERR-PATIENT-INACTIVE (err u107))
(define-constant ERR-INVALID-STATUS (err u108))

;; Organ type constants
(define-constant ORGAN-HEART u1)
(define-constant ORGAN-LIVER u2)
(define-constant ORGAN-KIDNEY u3)
(define-constant ORGAN-LUNG u4)
(define-constant ORGAN-PANCREAS u5)
(define-constant ORGAN-CORNEA u6)

;; Blood type constants
(define-constant BLOOD-TYPE-O-POS u1)
(define-constant BLOOD-TYPE-O-NEG u2)
(define-constant BLOOD-TYPE-A-POS u3)
(define-constant BLOOD-TYPE-A-NEG u4)
(define-constant BLOOD-TYPE-B-POS u5)
(define-constant BLOOD-TYPE-B-NEG u6)
(define-constant BLOOD-TYPE-AB-POS u7)
(define-constant BLOOD-TYPE-AB-NEG u8)

;; Urgency levels (1-4, where 4 is most urgent)
(define-constant URGENCY-LOW u1)
(define-constant URGENCY-MEDIUM u2)
(define-constant URGENCY-HIGH u3)
(define-constant URGENCY-CRITICAL u4)

;; Patient status constants
(define-constant STATUS-ACTIVE u1)
(define-constant STATUS-MATCHED u2)
(define-constant STATUS-TRANSPLANTED u3)
(define-constant STATUS-INACTIVE u4)
(define-constant STATUS-DECEASED u5)

;; Data Variables
(define-data-var next-patient-id uint u1)
(define-data-var total-patients uint u0)
(define-data-var total-active-patients uint u0)

;; Patient registry with comprehensive medical information
(define-map patients
    uint ;; patient-id
    {
        patient-address: principal,
        organ-type: uint,
        blood-type: uint,
        urgency-score: uint,
        registration-time: uint,
        medical-center: principal,
        status: uint,
        last-updated: uint,
        geographic-region: (string-ascii 10),
        medical-notes: (string-ascii 200)
    }
)

;; Medical center authorization
(define-map authorized-centers
    principal
    {
        name: (string-ascii 100),
        license-number: (string-ascii 50),
        authorized-at: uint,
        is-active: bool,
        total-patients: uint
    }
)

;; Waitlist tracking by organ type
(define-map organ-waitlists
    uint ;; organ-type
    {
        total-waiting: uint,
        critical-patients: uint,
        average-wait-time: uint,
        last-allocation: uint
    }
)

;; Patient lookup by address
(define-map patient-lookup
    principal
    uint ;; patient-id
)

;; Blood type compatibility matrix
(define-map blood-compatibility
    uint ;; donor-blood-type
    (list 8 uint) ;; compatible recipient blood types
)

;; Allocation history for transparency
(define-map allocation-history
    uint ;; allocation-id
    {
        patient-id: uint,
        organ-type: uint,
        allocation-time: uint,
        medical-center: principal,
        urgency-at-allocation: uint,
        wait-time: uint
    }
)

(define-data-var next-allocation-id uint u1)

;; Private Functions

;; Initialize blood compatibility matrix
(define-private (init-blood-compatibility)
    (begin
        ;; O+ can receive from O+, O-
        (map-set blood-compatibility BLOOD-TYPE-O-POS (list BLOOD-TYPE-O-POS BLOOD-TYPE-O-NEG))
        ;; O- can only receive from O- (universal donor)
        (map-set blood-compatibility BLOOD-TYPE-O-NEG (list BLOOD-TYPE-O-NEG))
        ;; A+ can receive from A+, A-, O+, O-
        (map-set blood-compatibility BLOOD-TYPE-A-POS (list BLOOD-TYPE-A-POS BLOOD-TYPE-A-NEG BLOOD-TYPE-O-POS BLOOD-TYPE-O-NEG))
        ;; A- can receive from A-, O-
        (map-set blood-compatibility BLOOD-TYPE-A-NEG (list BLOOD-TYPE-A-NEG BLOOD-TYPE-O-NEG))
        ;; B+ can receive from B+, B-, O+, O-
        (map-set blood-compatibility BLOOD-TYPE-B-POS (list BLOOD-TYPE-B-POS BLOOD-TYPE-B-NEG BLOOD-TYPE-O-POS BLOOD-TYPE-O-NEG))
        ;; B- can receive from B-, O-
        (map-set blood-compatibility BLOOD-TYPE-B-NEG (list BLOOD-TYPE-B-NEG BLOOD-TYPE-O-NEG))
        ;; AB+ can receive from all types (universal recipient)
        (map-set blood-compatibility BLOOD-TYPE-AB-POS (list BLOOD-TYPE-AB-POS BLOOD-TYPE-AB-NEG BLOOD-TYPE-A-POS BLOOD-TYPE-A-NEG BLOOD-TYPE-B-POS BLOOD-TYPE-B-NEG BLOOD-TYPE-O-POS BLOOD-TYPE-O-NEG))
        ;; AB- can receive from AB-, A-, B-, O-
        (map-set blood-compatibility BLOOD-TYPE-AB-NEG (list BLOOD-TYPE-AB-NEG BLOOD-TYPE-A-NEG BLOOD-TYPE-B-NEG BLOOD-TYPE-O-NEG))
        true
    )
)

;; Initialize organ waitlists
(define-private (init-organ-waitlists)
    (begin
        (map-set organ-waitlists ORGAN-HEART {total-waiting: u0, critical-patients: u0, average-wait-time: u0, last-allocation: u0})
        (map-set organ-waitlists ORGAN-LIVER {total-waiting: u0, critical-patients: u0, average-wait-time: u0, last-allocation: u0})
        (map-set organ-waitlists ORGAN-KIDNEY {total-waiting: u0, critical-patients: u0, average-wait-time: u0, last-allocation: u0})
        (map-set organ-waitlists ORGAN-LUNG {total-waiting: u0, critical-patients: u0, average-wait-time: u0, last-allocation: u0})
        (map-set organ-waitlists ORGAN-PANCREAS {total-waiting: u0, critical-patients: u0, average-wait-time: u0, last-allocation: u0})
        (map-set organ-waitlists ORGAN-CORNEA {total-waiting: u0, critical-patients: u0, average-wait-time: u0, last-allocation: u0})
        true
    )
)

;; Validate organ type
(define-private (is-valid-organ-type (organ-type uint))
    (and (>= organ-type u1) (<= organ-type u6))
)

;; Validate blood type
(define-private (is-valid-blood-type (blood-type uint))
    (and (>= blood-type u1) (<= blood-type u8))
)

;; Validate urgency score
(define-private (is-valid-urgency (urgency uint))
    (and (>= urgency u1) (<= urgency u4))
)

;; Update waitlist statistics
(define-private (update-waitlist-stats (organ-type uint) (urgency uint) (increment bool))
    (let
        (
            (current-stats (unwrap! (map-get? organ-waitlists organ-type) false))
            (total-change (if increment u1 u0))
            (critical-change (if (and increment (is-eq urgency URGENCY-CRITICAL)) u1 
                                (if (and (not increment) (is-eq urgency URGENCY-CRITICAL)) u0 u0)))
            (new-total (if increment 
                          (+ (get total-waiting current-stats) u1)
                          (if (> (get total-waiting current-stats) u0)
                              (- (get total-waiting current-stats) u1)
                              u0)))
            (new-critical (if (and increment (is-eq urgency URGENCY-CRITICAL))
                             (+ (get critical-patients current-stats) u1)
                             (if (and (not increment) (is-eq urgency URGENCY-CRITICAL))
                                 (if (> (get critical-patients current-stats) u0)
                                     (- (get critical-patients current-stats) u1)
                                     u0)
                                 (get critical-patients current-stats))))
        )
        (map-set organ-waitlists organ-type
            (merge current-stats {
                total-waiting: new-total,
                critical-patients: new-critical
            })
        )
    )
)

;; Calculate priority score (higher = higher priority)
(define-private (calculate-priority-score (urgency uint) (wait-time uint))
    ;; Priority = (urgency * 1000) + (wait-time / 100)
    ;; This gives urgency much more weight than wait time
    (+ (* urgency u1000) (/ wait-time u100))
)

;; Public Functions

;; Initialize the contract (call once after deployment)
(define-public (initialize)
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
        (init-blood-compatibility)
        (init-organ-waitlists)
        (ok true)
    )
)

;; Authorize a medical center
(define-public (authorize-medical-center (center principal) (name (string-ascii 100)) (license-number (string-ascii 50)))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
        (map-set authorized-centers center {
            name: name,
            license-number: license-number,
            authorized-at: burn-block-height,
            is-active: true,
            total-patients: u0
        })
        (ok true)
    )
)

;; Register a patient for organ transplant waitlist
(define-public (register-patient
    (organ-type uint)
    (blood-type uint)
    (urgency-score uint)
    (geographic-region (string-ascii 10))
    (medical-notes (string-ascii 200))
)
    (let
        (
            (patient-id (var-get next-patient-id))
            (medical-center tx-sender)
        )
        ;; Validate inputs
        (asserts! (is-valid-organ-type organ-type) ERR-INVALID-ORGAN-TYPE)
        (asserts! (is-valid-blood-type blood-type) ERR-INVALID-BLOOD-TYPE)
        (asserts! (is-valid-urgency urgency-score) ERR-INVALID-URGENCY)
        
        ;; Verify medical center authorization
        (asserts! (is-some (map-get? authorized-centers medical-center)) ERR-NOT-MEDICAL-CENTER)
        
        ;; Ensure patient not already registered
        (asserts! (is-none (map-get? patient-lookup tx-sender)) ERR-ALREADY-REGISTERED)
        
        ;; Register patient
        (map-set patients patient-id {
            patient-address: tx-sender,
            organ-type: organ-type,
            blood-type: blood-type,
            urgency-score: urgency-score,
            registration-time: burn-block-height,
            medical-center: medical-center,
            status: STATUS-ACTIVE,
            last-updated: burn-block-height,
            geographic-region: geographic-region,
            medical-notes: medical-notes
        })
        
        ;; Create patient lookup
        (map-set patient-lookup tx-sender patient-id)
        
        ;; Update statistics
        (update-waitlist-stats organ-type urgency-score true)
        
        ;; Update medical center patient count
        (match (map-get? authorized-centers medical-center)
            center-info
            (map-set authorized-centers medical-center
                (merge center-info {total-patients: (+ (get total-patients center-info) u1)})
            )
            false
        )
        
        ;; Update global counters
        (var-set next-patient-id (+ patient-id u1))
        (var-set total-patients (+ (var-get total-patients) u1))
        (var-set total-active-patients (+ (var-get total-active-patients) u1))
        
        (ok patient-id)
    )
)

;; Update patient status (by medical center)
(define-public (update-patient-status (patient-id uint) (new-status uint) (new-urgency (optional uint)))
    (let
        (
            (patient-info (unwrap! (map-get? patients patient-id) ERR-NOT-FOUND))
            (medical-center tx-sender)
        )
        ;; Verify authorization
        (asserts! (is-eq medical-center (get medical-center patient-info)) ERR-UNAUTHORIZED)
        
        ;; Validate new status
        (asserts! (and (>= new-status u1) (<= new-status u5)) ERR-INVALID-STATUS)
        
        ;; Update patient record
        (map-set patients patient-id
            (merge patient-info {
                status: new-status,
                urgency-score: (default-to (get urgency-score patient-info) new-urgency),
                last-updated: burn-block-height
            })
        )
        
        ;; Update statistics if status changed to inactive
        (if (and (is-eq (get status patient-info) STATUS-ACTIVE) (not (is-eq new-status STATUS-ACTIVE)))
            (begin
                (update-waitlist-stats (get organ-type patient-info) (get urgency-score patient-info) false)
                (var-set total-active-patients (- (var-get total-active-patients) u1))
            )
            true
        )
        
        (ok true)
    )
)

;; Record organ allocation for transparency
(define-public (record-allocation (patient-id uint))
    (let
        (
            (patient-info (unwrap! (map-get? patients patient-id) ERR-NOT-FOUND))
            (allocation-id (var-get next-allocation-id))
            (wait-time (- burn-block-height (get registration-time patient-info)))
        )
        ;; Verify authorization
        (asserts! (is-eq tx-sender (get medical-center patient-info)) ERR-UNAUTHORIZED)
        
        ;; Ensure patient is active
        (asserts! (is-eq (get status patient-info) STATUS-ACTIVE) ERR-PATIENT-INACTIVE)
        
        ;; Record allocation
        (map-set allocation-history allocation-id {
            patient-id: patient-id,
            organ-type: (get organ-type patient-info),
            allocation-time: burn-block-height,
            medical-center: (get medical-center patient-info),
            urgency-at-allocation: (get urgency-score patient-info),
            wait-time: wait-time
        })
        
        ;; Update patient status to matched
        (map-set patients patient-id
            (merge patient-info {
                status: STATUS-MATCHED,
                last-updated: burn-block-height
            })
        )
        
        ;; Update waitlist statistics
        (update-waitlist-stats (get organ-type patient-info) (get urgency-score patient-info) false)
        (var-set total-active-patients (- (var-get total-active-patients) u1))
        
        ;; Update allocation counter
        (var-set next-allocation-id (+ allocation-id u1))
        
        (ok allocation-id)
    )
)

;; Read-only Functions

;; Get patient information
(define-read-only (get-patient (patient-id uint))
    (map-get? patients patient-id)
)

;; Get patient by address
(define-read-only (get-patient-by-address (patient-address principal))
    (match (map-get? patient-lookup patient-address)
        patient-id (map-get? patients patient-id)
        none
    )
)

;; Get waitlist statistics for organ type
(define-read-only (get-waitlist-stats (organ-type uint))
    (map-get? organ-waitlists organ-type)
)

;; Get patient's waitlist position (simplified)
(define-read-only (get-waitlist-position (patient-id uint))
    ;; Returns estimated position based on priority score
    ;; In production, this would involve more complex calculations
    (match (map-get? patients patient-id)
        patient-info
        (let
            (
                (wait-time (- burn-block-height (get registration-time patient-info)))
                (priority (calculate-priority-score (get urgency-score patient-info) wait-time))
            )
            (some priority)
        )
        none
    )
)

;; Check blood type compatibility
(define-read-only (check-blood-compatibility (donor-blood-type uint) (recipient-blood-type uint))
    (match (map-get? blood-compatibility recipient-blood-type)
        compatible-types
        (is-some (index-of compatible-types donor-blood-type))
        false
    )
)

;; Get medical center info
(define-read-only (get-medical-center (center principal))
    (map-get? authorized-centers center)
)

;; Get allocation history
(define-read-only (get-allocation-record (allocation-id uint))
    (map-get? allocation-history allocation-id)
)

;; Get contract statistics
(define-read-only (get-contract-stats)
    {
        total-patients: (var-get total-patients),
        active-patients: (var-get total-active-patients),
        next-patient-id: (var-get next-patient-id),
        next-allocation-id: (var-get next-allocation-id)
    }
)

