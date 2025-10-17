;; title: tractor-pool
;; version: 1.0.0
;; summary: TractoDAO Tractor Pool Management Contract
;; description: Manages shared farm machinery pools, bookings, usage tracking, and cost distribution for rural farming communities

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-params (err u103))
(define-constant err-not-available (err u104))
(define-constant err-booking-conflict (err u105))
(define-constant err-unauthorized (err u106))
(define-constant err-invalid-time (err u107))
(define-constant err-equipment-busy (err u108))
(define-constant err-insufficient-funds (err u109))
(define-constant err-usage-not-started (err u110))
(define-constant err-usage-already-ended (err u111))

;; Data variables
(define-data-var tractor-id-nonce uint u0)
(define-data-var booking-id-nonce uint u0)
(define-data-var total-pool-value uint u0)
(define-data-var maintenance-fund uint u0)

;; Tractor registry
(define-map tractors uint {
  owner: principal,
  name: (string-ascii 64),
  model: (string-ascii 64),
  year: uint,
  hours-capacity: uint,
  daily-rate: uint,
  maintenance-cost: uint,
  available: bool,
  total-hours: uint,
  total-earnings: uint
})

;; Booking system
(define-map bookings uint {
  tractor-id: uint,
  farmer: principal,
  start-time: uint,
  end-time: uint,
  total-cost: uint,
  status: (string-ascii 20),
  actual-hours: uint,
  efficiency-score: uint
})

;; Active usage tracking
(define-map active-usage uint {
  booking-id: uint,
  start-time: uint,
  current-location: (string-ascii 100),
  fuel-used: uint,
  operator: principal
})

;; Farmer balances and rewards
(define-map farmer-accounts principal {
  balance: uint,
  total-spent: uint,
  total-hours-used: uint,
  reputation-score: uint
})

;; Owner earnings tracking
(define-map owner-earnings principal {
  total-earnings: uint,
  maintenance-contributions: uint,
  equipment-count: uint
})

;; Equipment maintenance schedule
(define-map maintenance-schedule uint {
  next-maintenance: uint,
  maintenance-hours-due: uint,
  estimated-cost: uint,
  maintenance-type: (string-ascii 50)
})

;; Public functions

;; Register a new tractor in the pool
(define-public (register-tractor (name (string-ascii 64)) (model (string-ascii 64)) (year uint) (hours-capacity uint) (daily-rate uint))
  (begin
    (asserts! (> (len name) u0) err-invalid-params)
    (asserts! (> hours-capacity u0) err-invalid-params)
    (asserts! (> daily-rate u0) err-invalid-params)
    (asserts! (>= year u1990) err-invalid-params)
    
    (let ((tractor-id (+ (var-get tractor-id-nonce) u1)))
      ;; Register tractor
      (map-set tractors tractor-id {
        owner: tx-sender,
        name: name,
        model: model,
        year: year,
        hours-capacity: hours-capacity,
        daily-rate: daily-rate,
        maintenance-cost: (/ (* daily-rate u15) u100),
        available: true,
        total-hours: u0,
        total-earnings: u0
      })
      
      ;; Initialize maintenance schedule
      (map-set maintenance-schedule tractor-id {
        next-maintenance: (+ stacks-block-height u2160), ;; ~15 days
        maintenance-hours-due: u100,
        estimated-cost: (/ (* daily-rate u20) u100),
        maintenance-type: "Routine Check"
      })
      
      ;; Update owner stats
      (map-set owner-earnings tx-sender (merge
        (default-to
          {total-earnings: u0, maintenance-contributions: u0, equipment-count: u0}
          (map-get? owner-earnings tx-sender)
        )
        {equipment-count: (+ (get equipment-count (default-to {total-earnings: u0, maintenance-contributions: u0, equipment-count: u0} (map-get? owner-earnings tx-sender))) u1)}
      ))
      
      ;; Update pool value
      (var-set total-pool-value (+ (var-get total-pool-value) (* daily-rate u365)))
      ;; Increment tractor counter
      (var-set tractor-id-nonce tractor-id)
      
      (ok tractor-id)
    )
  )
)

;; Book equipment for specific time period
(define-public (book-equipment (tractor-id uint) (start-time uint) (end-time uint))
  (begin
    (asserts! (is-some (map-get? tractors tractor-id)) err-not-found)
    (asserts! (> end-time start-time) err-invalid-time)
    (asserts! (>= start-time stacks-block-height) err-invalid-time)
    
    (let
      (
        (tractor (unwrap-panic (map-get? tractors tractor-id)))
        (duration-days (/ (- end-time start-time) u144)) ;; ~1 day = 144 blocks
        (total-cost (* (get daily-rate tractor) (max duration-days u1)))
        (booking-id (+ (var-get booking-id-nonce) u1))
        (farmer-account (default-to {balance: u0, total-spent: u0, total-hours-used: u0, reputation-score: u100} (map-get? farmer-accounts tx-sender)))
      )
      
      ;; Check tractor availability
      (asserts! (get available tractor) err-not-available)
      ;; Check farmer has sufficient balance
      (asserts! (>= (get balance farmer-account) total-cost) err-insufficient-funds)
      ;; Check no booking conflicts
      (asserts! (is-booking-time-available tractor-id start-time end-time) err-booking-conflict)
      
      ;; Create booking
      (map-set bookings booking-id {
        tractor-id: tractor-id,
        farmer: tx-sender,
        start-time: start-time,
        end-time: end-time,
        total-cost: total-cost,
        status: "confirmed",
        actual-hours: u0,
        efficiency-score: u0
      })
      
      ;; Update farmer account
      (map-set farmer-accounts tx-sender (merge farmer-account {
        balance: (- (get balance farmer-account) total-cost),
        total-spent: (+ (get total-spent farmer-account) total-cost)
      }))
      
      ;; Increment booking counter
      (var-set booking-id-nonce booking-id)
      
      (ok booking-id)
    )
  )
)

;; Start using booked equipment
(define-public (start-usage (booking-id uint) (location (string-ascii 100)))
  (begin
    (asserts! (is-some (map-get? bookings booking-id)) err-not-found)
    
    (let ((booking (unwrap-panic (map-get? bookings booking-id))))
      ;; Verify booking belongs to caller
      (asserts! (is-eq (get farmer booking) tx-sender) err-unauthorized)
      ;; Check booking is confirmed
      (asserts! (is-eq (get status booking) "confirmed") err-invalid-params)
      ;; Check start time is valid
      (asserts! (>= stacks-block-height (get start-time booking)) err-invalid-time)
      (asserts! (<= stacks-block-height (get end-time booking)) err-invalid-time)
      
      ;; Record active usage
      (map-set active-usage (get tractor-id booking) {
        booking-id: booking-id,
        start-time: stacks-block-height,
        current-location: location,
        fuel-used: u0,
        operator: tx-sender
      })
      
      ;; Update booking status
      (map-set bookings booking-id (merge booking {
        status: "active"
      }))
      
      (ok true)
    )
  )
)

;; End equipment usage and log data
(define-public (end-usage (booking-id uint) (actual-hours uint) (fuel-used uint) (efficiency-score uint))
  (begin
    (asserts! (is-some (map-get? bookings booking-id)) err-not-found)
    (asserts! (<= efficiency-score u100) err-invalid-params)
    
    (let
      (
        (booking (unwrap-panic (map-get? bookings booking-id)))
        (tractor (unwrap-panic (map-get? tractors (get tractor-id booking))))
        (usage-data (map-get? active-usage (get tractor-id booking)))
      )
      
      ;; Verify booking and usage
      (asserts! (is-eq (get farmer booking) tx-sender) err-unauthorized)
      (asserts! (is-eq (get status booking) "active") err-usage-not-started)
      (asserts! (is-some usage-data) err-usage-not-started)
      
      ;; Calculate maintenance contribution (15% of cost)
      (let ((maintenance-contribution (/ (* (get total-cost booking) u15) u100)))
        ;; Update booking with actual usage data
        (map-set bookings booking-id (merge booking {
          status: "completed",
          actual-hours: actual-hours,
          efficiency-score: efficiency-score
        }))
        
        ;; Update tractor stats
        (map-set tractors (get tractor-id booking) (merge tractor {
          total-hours: (+ (get total-hours tractor) actual-hours),
          total-earnings: (+ (get total-earnings tractor) (get total-cost booking))
        }))
        
        ;; Update farmer stats
        (let ((farmer-account (default-to {balance: u0, total-spent: u0, total-hours-used: u0, reputation-score: u100} (map-get? farmer-accounts tx-sender))))
          (map-set farmer-accounts tx-sender (merge farmer-account {
            total-hours-used: (+ (get total-hours-used farmer-account) actual-hours),
            reputation-score: (calculate-reputation-score (get reputation-score farmer-account) efficiency-score)
          }))
        )
        
        ;; Update owner earnings
        (let ((owner-account (default-to {total-earnings: u0, maintenance-contributions: u0, equipment-count: u0} (map-get? owner-earnings (get owner tractor)))))
          (map-set owner-earnings (get owner tractor) (merge owner-account {
            total-earnings: (+ (get total-earnings owner-account) (- (get total-cost booking) maintenance-contribution)),
            maintenance-contributions: (+ (get maintenance-contributions owner-account) maintenance-contribution)
          }))
        )
        
        ;; Add to maintenance fund
        (var-set maintenance-fund (+ (var-get maintenance-fund) maintenance-contribution))
        
        ;; Clear active usage
        (map-delete active-usage (get tractor-id booking))
        
        (ok true)
      )
    )
  )
)

;; Add funds to farmer account
(define-public (deposit-funds (amount uint))
  (begin
    (asserts! (> amount u0) err-invalid-params)
    
    ;; Transfer STX to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Update farmer balance
    (let ((current-account (default-to {balance: u0, total-spent: u0, total-hours-used: u0, reputation-score: u100} (map-get? farmer-accounts tx-sender))))
      (map-set farmer-accounts tx-sender (merge current-account {
        balance: (+ (get balance current-account) amount)
      }))
    )
    
    (ok amount)
  )
)

;; Withdraw earnings (for equipment owners)
(define-public (withdraw-earnings (amount uint))
  (begin
    (asserts! (> amount u0) err-invalid-params)
    
    (let ((earnings-account (default-to {total-earnings: u0, maintenance-contributions: u0, equipment-count: u0} (map-get? owner-earnings tx-sender))))
      (asserts! (>= (get total-earnings earnings-account) amount) err-insufficient-funds)
      
      ;; Update earnings account
      (map-set owner-earnings tx-sender (merge earnings-account {
        total-earnings: (- (get total-earnings earnings-account) amount)
      }))
      
      ;; Transfer STX to owner
      (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
      
      (ok amount)
    )
  )
)

;; Update tractor availability
(define-public (set-tractor-availability (tractor-id uint) (available bool))
  (begin
    (asserts! (is-some (map-get? tractors tractor-id)) err-not-found)
    
    (let ((tractor (unwrap-panic (map-get? tractors tractor-id))))
      (asserts! (is-eq (get owner tractor) tx-sender) err-unauthorized)
      
      (map-set tractors tractor-id (merge tractor {
        available: available
      }))
      
      (ok available)
    )
  )
)

;; Read-only functions

;; Get tractor details
(define-read-only (get-tractor (tractor-id uint))
  (map-get? tractors tractor-id)
)

;; Get booking details
(define-read-only (get-booking (booking-id uint))
  (map-get? bookings booking-id)
)

;; Get farmer account
(define-read-only (get-farmer-account (farmer principal))
  (default-to 
    {balance: u0, total-spent: u0, total-hours-used: u0, reputation-score: u100}
    (map-get? farmer-accounts farmer)
  )
)

;; Get owner earnings
(define-read-only (get-owner-earnings (owner principal))
  (default-to
    {total-earnings: u0, maintenance-contributions: u0, equipment-count: u0}
    (map-get? owner-earnings owner)
  )
)

;; Get pool statistics
(define-read-only (get-pool-stats)
  {
    total-tractors: (var-get tractor-id-nonce),
    total-bookings: (var-get booking-id-nonce),
    pool-value: (var-get total-pool-value),
    maintenance-fund: (var-get maintenance-fund)
  }
)

;; Get active usage for tractor
(define-read-only (get-active-usage (tractor-id uint))
  (map-get? active-usage tractor-id)
)

;; Check if tractor is available for booking
(define-read-only (is-tractor-available (tractor-id uint) (start-time uint) (end-time uint))
  (match (map-get? tractors tractor-id)
    tractor (and 
      (get available tractor)
      (is-booking-time-available tractor-id start-time end-time)
    )
    false
  )
)

;; Private functions

;; Check if booking time slot is available
(define-private (is-booking-time-available (tractor-id uint) (start-time uint) (end-time uint))
  ;; Simplified availability check - in production would check against all bookings
  (is-none (map-get? active-usage tractor-id))
)

;; Calculate updated reputation score
(define-private (calculate-reputation-score (current-score uint) (efficiency-score uint))
  (let ((weighted-score (+ (/ (* current-score u9) u10) (/ efficiency-score u10))))
    (min weighted-score u100)
  )
)

;; Get maximum of two uints
(define-private (max (a uint) (b uint))
  (if (>= a b) a b)
)

;; Get minimum of two uints
(define-private (min (a uint) (b uint))
  (if (<= a b) a b)
)

