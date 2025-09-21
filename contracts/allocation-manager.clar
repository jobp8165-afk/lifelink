;; Allocation Manager Smart Contract
;; Handles organ availability, matching algorithms, and fair allocation decisions
;; Ensures transparent and ethical organ distribution based on medical criteria

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-ORGAN-NOT-AVAILABLE (err u201))
(define-constant ERR-INVALID-ORGAN-TYPE (err u202))
(define-constant ERR-INVALID-BLOOD-TYPE (err u203))
(define-constant ERR-NOT-MEDICAL-CENTER (err u204))
(define-constant ERR-ALREADY-ALLOCATED (err u205))
(define-constant ERR-NO-COMPATIBLE-RECIPIENTS (err u206))
(define-constant ERR-ORGAN-EXPIRED (err u207))
(define-constant ERR-INVALID-TRANSPORT-TIME (err u208))

;; Organ type constants (matching organ-registry.clar)
(define-constant ORGAN-HEART u1)
(define-constant ORGAN-LIVER u2)
(define-constant ORGAN-KIDNEY u3)
(define-constant ORGAN-LUNG u4)
(define-constant ORGAN-PANCREAS u5)
(define-constant ORGAN-CORNEA u6)

;; Blood type constants (matching organ-registry.clar)
(define-constant BLOOD-TYPE-O-POS u1)
(define-constant BLOOD-TYPE-O-NEG u2)
(define-constant BLOOD-TYPE-A-POS u3)
(define-constant BLOOD-TYPE-A-NEG u4)
(define-constant BLOOD-TYPE-B-POS u5)
(define-constant BLOOD-TYPE-B-NEG u6)
(define-constant BLOOD-TYPE-AB-POS u7)
(define-constant BLOOD-TYPE-AB-NEG u8)

;; Organ viability time limits (in blocks)
(define-constant HEART-VIABILITY u144) ;; ~24 hours (10 min blocks)
(define-constant LIVER-VIABILITY u720) ;; ~5 days
(define-constant KIDNEY-VIABILITY u2160) ;; ~15 days
(define-constant LUNG-VIABILITY u144) ;; ~24 hours
(define-constant PANCREAS-VIABILITY u720) ;; ~5 days
(define-constant CORNEA-VIABILITY u4320) ;; ~30 days

;; Geographic zones for transport optimization
(define-constant ZONE-LOCAL u1) ;; Same city
(define-constant ZONE-REGIONAL u2) ;; Same state/region
(define-constant ZONE-NATIONAL u3) ;; Same country
(define-constant ZONE-INTERNATIONAL u4) ;; Cross-border

;; Data Variables
(define-data-var next-organ-id uint u1)
(define-data-var total-available-organs uint u0)
(define-data-var total-successful-allocations uint u0)
(define-data-var next-match-id uint u1)

;; Available organ registry
(define-map available-organs
    uint ;; organ-id
    {
        organ-type: uint,
        blood-type: uint,
        donor-id: (string-ascii 50),
        medical-center: principal,
        availability-time: uint,
        expiration-time: uint,
        geographic-zone: uint,
        transport-time: uint,
        status: (string-ascii 20),
        medical-notes: (string-ascii 200)
    }
)

;; Medical center authorization (separate from registry for independence)
(define-map authorized-allocation-centers
    principal
    {
        name: (string-ascii 100),
        zone: uint,
        authorized-at: uint,
        successful-allocations: uint,
        is-active: bool
    }
)

;; Organ matching records for transparency
(define-map organ-matches
    uint ;; match-id
    {
        organ-id: uint,
        matched-recipients: (list 10 uint), ;; patient IDs ranked by priority
        matching-algorithm: (string-ascii 50),
        match-time: uint,
        final-allocation: (optional uint), ;; selected patient ID
        allocation-reason: (string-ascii 200)
    }
)

;; Blood compatibility matrix (recipient -> compatible donor types)
(define-map recipient-compatibility
    uint ;; recipient-blood-type
    (list 8 uint) ;; compatible donor blood types
)

;; Organ viability time limits
(define-map organ-viability
    uint ;; organ-type
    uint ;; viability-time-blocks
)

;; Allocation decision audit trail
(define-map allocation-decisions
    uint ;; decision-id
    {
        organ-id: uint,
        patient-id: uint,
        decision-time: uint,
        deciding-center: principal,
        priority-score: uint,
        urgency-level: uint,
        compatibility-score: uint,
        geographic-score: uint,
        final-score: uint,
        decision-notes: (string-ascii 200)
    }
)

(define-data-var next-decision-id uint u1)

;; Private Functions

;; Initialize blood compatibility matrix for recipients
(define-private (init-recipient-compatibility)
    (begin
        ;; O+ can receive from O+, O-
        (map-set recipient-compatibility BLOOD-TYPE-O-POS (list BLOOD-TYPE-O-POS BLOOD-TYPE-O-NEG))
        ;; O- can only receive from O-
        (map-set recipient-compatibility BLOOD-TYPE-O-NEG (list BLOOD-TYPE-O-NEG))
        ;; A+ can receive from A+, A-, O+, O-
        (map-set recipient-compatibility BLOOD-TYPE-A-POS (list BLOOD-TYPE-A-POS BLOOD-TYPE-A-NEG BLOOD-TYPE-O-POS BLOOD-TYPE-O-NEG))
        ;; A- can receive from A-, O-
        (map-set recipient-compatibility BLOOD-TYPE-A-NEG (list BLOOD-TYPE-A-NEG BLOOD-TYPE-O-NEG))
        ;; B+ can receive from B+, B-, O+, O-
        (map-set recipient-compatibility BLOOD-TYPE-B-POS (list BLOOD-TYPE-B-POS BLOOD-TYPE-B-NEG BLOOD-TYPE-O-POS BLOOD-TYPE-O-NEG))
        ;; B- can receive from B-, O-
        (map-set recipient-compatibility BLOOD-TYPE-B-NEG (list BLOOD-TYPE-B-NEG BLOOD-TYPE-O-NEG))
        ;; AB+ can receive from all types (universal recipient)
        (map-set recipient-compatibility BLOOD-TYPE-AB-POS (list BLOOD-TYPE-AB-POS BLOOD-TYPE-AB-NEG BLOOD-TYPE-A-POS BLOOD-TYPE-A-NEG BLOOD-TYPE-B-POS BLOOD-TYPE-B-NEG BLOOD-TYPE-O-POS BLOOD-TYPE-O-NEG))
        ;; AB- can receive from AB-, A-, B-, O-
        (map-set recipient-compatibility BLOOD-TYPE-AB-NEG (list BLOOD-TYPE-AB-NEG BLOOD-TYPE-A-NEG BLOOD-TYPE-B-NEG BLOOD-TYPE-O-NEG))
        true
    )
)

;; Initialize organ viability times
(define-private (init-organ-viability)
    (begin
        (map-set organ-viability ORGAN-HEART HEART-VIABILITY)
        (map-set organ-viability ORGAN-LIVER LIVER-VIABILITY)
        (map-set organ-viability ORGAN-KIDNEY KIDNEY-VIABILITY)
        (map-set organ-viability ORGAN-LUNG LUNG-VIABILITY)
        (map-set organ-viability ORGAN-PANCREAS PANCREAS-VIABILITY)
        (map-set organ-viability ORGAN-CORNEA CORNEA-VIABILITY)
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

;; Check if organ is still viable
(define-private (is-organ-viable (organ-id uint))
    (match (map-get? available-organs organ-id)
        organ-info
        (< burn-block-height (get expiration-time organ-info))
        false
    )
)

;; Calculate blood type compatibility score
(define-private (calculate-blood-compatibility-score (donor-blood-type uint) (recipient-blood-type uint))
    (match (map-get? recipient-compatibility recipient-blood-type)
        compatible-types
        (if (is-some (index-of compatible-types donor-blood-type))
            u100 ;; Perfect compatibility
            u0   ;; No compatibility
        )
        u0
    )
)

;; Calculate geographic compatibility score (lower transport time = higher score)
(define-private (calculate-geographic-score (transport-time uint))
    (if (<= transport-time u4)
        u100 ;; Local - excellent
        (if (<= transport-time u12)
            u75  ;; Regional - good
            (if (<= transport-time u24)
                u50  ;; National - acceptable
                u25  ;; International - last resort
            )
        )
    )
)

;; Calculate overall allocation score
(define-private (calculate-allocation-score (urgency uint) (wait-time uint) (blood-compatibility uint) (geographic uint))
    ;; Weighted scoring: urgency (40%) + wait-time (30%) + blood-compatibility (20%) + geographic (10%)
    (+
        (* urgency u400)
        (/ (* wait-time u300) u1000)
        (* blood-compatibility u2)
        (/ (* geographic u100) u100)
    )
)

;; Public Functions

;; Initialize the contract (call once after deployment)
(define-public (initialize)
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
        (init-recipient-compatibility)
        (init-organ-viability)
        (ok true)
    )
)

;; Authorize a medical center for allocation
(define-public (authorize-allocation-center (center principal) (name (string-ascii 100)) (zone uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
        (map-set authorized-allocation-centers center {
            name: name,
            zone: zone,
            authorized-at: burn-block-height,
            successful-allocations: u0,
            is-active: true
        })
        (ok true)
    )
)

;; Register an available organ
(define-public (register-organ
    (organ-type uint)
    (blood-type uint)
    (donor-id (string-ascii 50))
    (transport-time uint)
    (geographic-zone uint)
    (medical-notes (string-ascii 200))
)
    (let
        (
            (organ-id (var-get next-organ-id))
            (medical-center tx-sender)
            (viability-time (unwrap! (map-get? organ-viability organ-type) ERR-INVALID-ORGAN-TYPE))
            (expiration-time (+ burn-block-height viability-time))
        )
        ;; Validate inputs
        (asserts! (is-valid-organ-type organ-type) ERR-INVALID-ORGAN-TYPE)
        (asserts! (is-valid-blood-type blood-type) ERR-INVALID-BLOOD-TYPE)
        (asserts! (<= transport-time u48) ERR-INVALID-TRANSPORT-TIME) ;; Max 48 hours transport
        
        ;; Verify medical center authorization
        (asserts! (is-some (map-get? authorized-allocation-centers medical-center)) ERR-NOT-MEDICAL-CENTER)
        
        ;; Register organ
        (map-set available-organs organ-id {
            organ-type: organ-type,
            blood-type: blood-type,
            donor-id: donor-id,
            medical-center: medical-center,
            availability-time: burn-block-height,
            expiration-time: expiration-time,
            geographic-zone: geographic-zone,
            transport-time: transport-time,
            status: "available",
            medical-notes: medical-notes
        })
        
        ;; Update counters
        (var-set next-organ-id (+ organ-id u1))
        (var-set total-available-organs (+ (var-get total-available-organs) u1))
        
        (ok organ-id)
    )
)

;; Match organ to compatible recipients (simulation)
(define-public (match-organ (organ-id uint) (candidate-recipients (list 10 uint)))
    (let
        (
            (organ-info (unwrap! (map-get? available-organs organ-id) ERR-ORGAN-NOT-AVAILABLE))
            (match-id (var-get next-match-id))
        )
        ;; Verify authorization
        (asserts! (is-eq tx-sender (get medical-center organ-info)) ERR-UNAUTHORIZED)
        
        ;; Check organ viability
        (asserts! (is-organ-viable organ-id) ERR-ORGAN-EXPIRED)
        
        ;; Verify organ is still available
        (asserts! (is-eq (get status organ-info) "available") ERR-ALREADY-ALLOCATED)
        
        ;; Record matching process
        (map-set organ-matches match-id {
            organ-id: organ-id,
            matched-recipients: candidate-recipients,
            matching-algorithm: "priority-urgency-compatibility",
            match-time: burn-block-height,
            final-allocation: none,
            allocation-reason: "pending-selection"
        })
        
        (var-set next-match-id (+ match-id u1))
        (ok match-id)
    )
)

;; Allocate organ to specific patient
(define-public (allocate-organ
    (organ-id uint)
    (patient-id uint)
    (urgency-level uint)
    (priority-score uint)
    (compatibility-score uint)
    (geographic-score uint)
    (decision-notes (string-ascii 200))
)
    (let
        (
            (organ-info (unwrap! (map-get? available-organs organ-id) ERR-ORGAN-NOT-AVAILABLE))
            (decision-id (var-get next-decision-id))
            (final-score (calculate-allocation-score urgency-level priority-score compatibility-score geographic-score))
        )
        ;; Verify authorization
        (asserts! (is-eq tx-sender (get medical-center organ-info)) ERR-UNAUTHORIZED)
        
        ;; Check organ viability
        (asserts! (is-organ-viable organ-id) ERR-ORGAN-EXPIRED)
        
        ;; Verify organ is still available
        (asserts! (is-eq (get status organ-info) "available") ERR-ALREADY-ALLOCATED)
        
        ;; Record allocation decision
        (map-set allocation-decisions decision-id {
            organ-id: organ-id,
            patient-id: patient-id,
            decision-time: burn-block-height,
            deciding-center: tx-sender,
            priority-score: priority-score,
            urgency-level: urgency-level,
            compatibility-score: compatibility-score,
            geographic-score: geographic-score,
            final-score: final-score,
            decision-notes: decision-notes
        })
        
        ;; Update organ status
        (map-set available-organs organ-id
            (merge organ-info {status: "allocated"})
        )
        
        ;; Update statistics
        (var-set total-available-organs (- (var-get total-available-organs) u1))
        (var-set total-successful-allocations (+ (var-get total-successful-allocations) u1))
        (var-set next-decision-id (+ decision-id u1))
        
        ;; Update medical center success count
        (match (map-get? authorized-allocation-centers tx-sender)
            center-info
            (map-set authorized-allocation-centers tx-sender
                (merge center-info {successful-allocations: (+ (get successful-allocations center-info) u1)})
            )
            false
        )
        
        (ok decision-id)
    )
)

;; Mark organ as expired/unavailable
(define-public (mark-organ-expired (organ-id uint))
    (let
        (
            (organ-info (unwrap! (map-get? available-organs organ-id) ERR-ORGAN-NOT-AVAILABLE))
        )
        ;; Verify authorization
        (asserts! (is-eq tx-sender (get medical-center organ-info)) ERR-UNAUTHORIZED)
        
        ;; Update organ status
        (map-set available-organs organ-id
            (merge organ-info {status: "expired"})
        )
        
        ;; Update available count if was still available
        (if (is-eq (get status organ-info) "available")
            (var-set total-available-organs (- (var-get total-available-organs) u1))
            true
        )
        
        (ok true)
    )
)

;; Read-only Functions

;; Get organ information
(define-read-only (get-organ (organ-id uint))
    (map-get? available-organs organ-id)
)

;; Get matching record
(define-read-only (get-match-record (match-id uint))
    (map-get? organ-matches match-id)
)

;; Get allocation decision
(define-read-only (get-allocation-decision (decision-id uint))
    (map-get? allocation-decisions decision-id)
)

;; Get medical center allocation info
(define-read-only (get-allocation-center (center principal))
    (map-get? authorized-allocation-centers center)
)

;; Check blood type compatibility
(define-read-only (check-recipient-compatibility (donor-blood-type uint) (recipient-blood-type uint))
    (match (map-get? recipient-compatibility recipient-blood-type)
        compatible-types
        (is-some (index-of compatible-types donor-blood-type))
        false
    )
)

;; Get organ viability time
(define-read-only (get-organ-viability-time (organ-type uint))
    (map-get? organ-viability organ-type)
)

;; Get allocation statistics
(define-read-only (get-allocation-stats)
    {
        total-available-organs: (var-get total-available-organs),
        total-successful-allocations: (var-get total-successful-allocations),
        next-organ-id: (var-get next-organ-id),
        next-decision-id: (var-get next-decision-id)
    }
)

;; Calculate compatibility score for external use
(define-read-only (calculate-compatibility-score (donor-blood-type uint) (recipient-blood-type uint) (transport-time uint))
    (let
        (
            (blood-score (calculate-blood-compatibility-score donor-blood-type recipient-blood-type))
            (geo-score (calculate-geographic-score transport-time))
        )
        {
            blood-compatibility: blood-score,
            geographic-score: geo-score,
            combined-score: (+ blood-score geo-score)
        }
    )
)

