;; title: governance
;; version: 1.0.0
;; summary: TractoDAO Governance Smart Contract
;; description: Manages DAO governance for rural farming communities including farmer membership, proposal voting, and treasury management

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-member (err u201))
(define-constant err-insufficient-stake (err u202))
(define-constant err-proposal-not-found (err u203))
(define-constant err-already-voted (err u204))
(define-constant err-voting-ended (err u205))
(define-constant err-voting-active (err u206))
(define-constant err-insufficient-quorum (err u207))
(define-constant err-proposal-not-approved (err u208))
(define-constant err-already-executed (err u209))
(define-constant err-invalid-parameters (err u210))
(define-constant err-member-exists (err u211))
(define-constant err-invalid-proposal-type (err u212))
(define-constant err-insufficient-funds (err u213))

;; Minimum stake required to join DAO (500 STX for farmers)
(define-constant min-farmer-stake u500000000)

;; Minimum stake for premium membership (2000 STX)
(define-constant min-premium-stake u2000000000)

;; Minimum stake to create proposals (1000 STX)
(define-constant min-proposal-stake u1000000000)

;; Quorum percentage (25% for farming communities)
(define-constant quorum-percentage u25)

;; Voting period in blocks (approximately 10 days for rural decision-making)
(define-constant default-voting-period u1440)

;; Data variables
(define-data-var total-members uint u0)
(define-data-var total-premium-members uint u0)
(define-data-var proposal-id-nonce uint u0)
(define-data-var treasury-balance uint u0)
(define-data-var emergency-fund uint u0)

;; Member management
(define-map farmers principal {
  stake-amount: uint,
  join-height: uint,
  membership-tier: (string-ascii 20),
  voting-power: uint,
  proposals-created: uint,
  votes-cast: uint,
  last-activity-height: uint,
  reputation-score: uint,
  active: bool
})

;; Proposal management
(define-map proposals uint {
  creator: principal,
  title: (string-ascii 100),
  description: (string-ascii 500),
  proposal-type: (string-ascii 30),
  target: (optional principal),
  amount: uint,
  start-height: uint,
  end-height: uint,
  yes-votes: uint,
  no-votes: uint,
  total-voters: uint,
  executed: bool,
  approved: bool,
  emergency: bool
})

;; Vote tracking
(define-map votes {proposal-id: uint, voter: principal} {
  vote: bool,
  voting-power: uint,
  block-height: uint,
  comment: (string-ascii 200)
})

;; Treasury transactions
(define-map treasury-history uint {
  transaction-type: (string-ascii 30),
  amount: uint,
  recipient: (optional principal),
  proposal-id: (optional uint),
  block-height: uint,
  description: (string-ascii 200)
})

(define-data-var transaction-id-nonce uint u0)

;; Equipment purchase requests
(define-map equipment-requests uint {
  equipment-type: (string-ascii 50),
  estimated-cost: uint,
  annual-revenue: uint,
  maintenance-cost: uint,
  community-benefit: uint,
  proposal-id: uint
})

;; Dispute resolution
(define-map disputes uint {
  complainant: principal,
  respondent: principal,
  dispute-type: (string-ascii 30),
  description: (string-ascii 300),
  evidence: (string-ascii 200),
  status: (string-ascii 20),
  resolution: (string-ascii 200),
  mediator: (optional principal)
})

(define-data-var dispute-id-nonce uint u0)

;; Public functions

;; Register as a DAO farmer
(define-public (register-farmer (stake-amount uint))
  (begin
    ;; Validate minimum stake
    (asserts! (>= stake-amount min-farmer-stake) err-insufficient-stake)
    ;; Check if user is not already a member
    (asserts! (is-none (map-get? farmers tx-sender)) err-member-exists)
    
    ;; Transfer stake from user to contract
    (try! (stx-transfer? stake-amount tx-sender (as-contract tx-sender)))
    
    ;; Determine membership tier and voting power
    (let
      (
        (membership-tier (if (>= stake-amount min-premium-stake) "premium" "basic"))
        (voting-power (calculate-voting-power stake-amount))
      )
      
      ;; Register farmer
      (map-set farmers tx-sender {
        stake-amount: stake-amount,
        join-height: stacks-block-height,
        membership-tier: membership-tier,
        voting-power: voting-power,
        proposals-created: u0,
        votes-cast: u0,
        last-activity-height: stacks-block-height,
        reputation-score: u100,
        active: true
      })
      
      ;; Update member counters
      (var-set total-members (+ (var-get total-members) u1))
      (if (is-eq membership-tier "premium")
        (var-set total-premium-members (+ (var-get total-premium-members) u1))
        true
      )
      
      ;; Add to treasury
      (var-set treasury-balance (+ (var-get treasury-balance) stake-amount))
      
      ;; Reserve 20% for emergency fund
      (let ((emergency-contribution (/ (* stake-amount u20) u100)))
        (var-set emergency-fund (+ (var-get emergency-fund) emergency-contribution))
        (var-set treasury-balance (- (var-get treasury-balance) emergency-contribution))
      )
      
      ;; Record treasury transaction
      (record-treasury-transaction "farmer_registration" stake-amount none none "New farmer joined DAO")
      
      (ok voting-power)
    )
  )
)

;; Create a governance proposal
(define-public (create-proposal (title (string-ascii 100)) (description (string-ascii 500)) (proposal-type (string-ascii 30)) (target (optional principal)) (amount uint) (emergency bool))
  (begin
    ;; Check if sender is a member
    (asserts! (is-farmer tx-sender) err-not-member)
    ;; Check if farmer has sufficient stake for proposals
    (let ((farmer-data (unwrap-panic (map-get? farmers tx-sender))))
      (asserts! (>= (get stake-amount farmer-data) min-proposal-stake) err-insufficient-stake)
    )
    ;; Validate proposal type
    (asserts! (is-valid-proposal-type proposal-type) err-invalid-proposal-type)
    
    (let
      (
        (new-proposal-id (+ (var-get proposal-id-nonce) u1))
        (voting-period (if emergency u720 default-voting-period)) ;; Emergency: 5 days, Normal: 10 days
        (end-height (+ stacks-block-height voting-period))
        (farmer-data (unwrap-panic (map-get? farmers tx-sender)))
      )
      ;; Create proposal
      (map-set proposals new-proposal-id {
        creator: tx-sender,
        title: title,
        description: description,
        proposal-type: proposal-type,
        target: target,
        amount: amount,
        start-height: stacks-block-height,
        end-height: end-height,
        yes-votes: u0,
        no-votes: u0,
        total-voters: u0,
        executed: false,
        approved: false,
        emergency: emergency
      })
      
      ;; Update farmer's proposal count
      (map-set farmers tx-sender (merge farmer-data {
        proposals-created: (+ (get proposals-created farmer-data) u1),
        last-activity-height: stacks-block-height
      }))
      
      ;; Update nonce
      (var-set proposal-id-nonce new-proposal-id)
      
      (ok new-proposal-id)
    )
  )
)

;; Cast vote on proposal
(define-public (cast-vote (proposal-id uint) (vote bool) (comment (string-ascii 200)))
  (begin
    ;; Check if sender is a member
    (asserts! (is-farmer tx-sender) err-not-member)
    ;; Check if proposal exists
    (asserts! (is-some (map-get? proposals proposal-id)) err-proposal-not-found)
    ;; Check if user hasn't voted yet
    (asserts! (is-none (map-get? votes {proposal-id: proposal-id, voter: tx-sender})) err-already-voted)
    
    (let
      (
        (proposal (unwrap-panic (map-get? proposals proposal-id)))
        (farmer-data (unwrap-panic (map-get? farmers tx-sender)))
        (voting-power (get voting-power farmer-data))
      )
      ;; Check if voting is still active
      (asserts! (<= stacks-block-height (get end-height proposal)) err-voting-ended)
      
      ;; Record vote
      (map-set votes {proposal-id: proposal-id, voter: tx-sender} {
        vote: vote,
        voting-power: voting-power,
        block-height: stacks-block-height,
        comment: comment
      })
      
      ;; Update proposal vote counts
      (map-set proposals proposal-id (merge proposal {
        yes-votes: (if vote (+ (get yes-votes proposal) voting-power) (get yes-votes proposal)),
        no-votes: (if vote (get no-votes proposal) (+ (get no-votes proposal) voting-power)),
        total-voters: (+ (get total-voters proposal) u1)
      }))
      
      ;; Update farmer's vote count and activity
      (map-set farmers tx-sender (merge farmer-data {
        votes-cast: (+ (get votes-cast farmer-data) u1),
        last-activity-height: stacks-block-height,
        reputation-score: (min (+ (get reputation-score farmer-data) u1) u150) ;; Boost reputation for participation
      }))
      
      (ok vote)
    )
  )
)

;; Execute approved proposal
(define-public (execute-proposal (proposal-id uint))
  (begin
    ;; Check if proposal exists
    (asserts! (is-some (map-get? proposals proposal-id)) err-proposal-not-found)
    
    (let ((proposal (unwrap-panic (map-get? proposals proposal-id))))
      ;; Check if voting has ended
      (asserts! (> stacks-block-height (get end-height proposal)) err-voting-active)
      ;; Check if not already executed
      (asserts! (not (get executed proposal)) err-already-executed)
      
      ;; Check if proposal has sufficient support
      (let
        (
          (total-voting-power (calculate-total-voting-power))
          (yes-votes (get yes-votes proposal))
          (no-votes (get no-votes proposal))
          (total-votes (+ yes-votes no-votes))
          (quorum-required (/ (* total-voting-power quorum-percentage) u100))
          (proposal-approved (and (>= total-votes quorum-required) (> yes-votes no-votes)))
        )
        
        ;; Mark proposal as executed and set approval status
        (map-set proposals proposal-id (merge proposal {
          executed: true,
          approved: proposal-approved
        }))
        
        ;; Execute proposal if approved
        (if proposal-approved
          (begin
            ;; Execute based on proposal type
            (try! (execute-proposal-action proposal))
            (ok true)
          )
          (ok false)
        )
      )
    )
  )
)

;; Create equipment purchase request
(define-public (request-equipment (equipment-type (string-ascii 50)) (estimated-cost uint) (annual-revenue uint) (maintenance-cost uint) (community-benefit uint) (description (string-ascii 500)))
  (begin
    (asserts! (is-farmer tx-sender) err-not-member)
    (asserts! (> estimated-cost u0) err-invalid-parameters)
    
    ;; Create equipment purchase proposal
    (let ((proposal-id (try! (create-proposal 
      "Equipment Purchase Request"
      description
      "equipment_purchase"
      none
      estimated-cost
      false
    ))))
      ;; Record equipment request details
      (map-set equipment-requests proposal-id {
        equipment-type: equipment-type,
        estimated-cost: estimated-cost,
        annual-revenue: annual-revenue,
        maintenance-cost: maintenance-cost,
        community-benefit: community-benefit,
        proposal-id: proposal-id
      })
      
      (ok proposal-id)
    )
  )
)

;; File a dispute
(define-public (file-dispute (respondent principal) (dispute-type (string-ascii 30)) (description (string-ascii 300)) (evidence (string-ascii 200)))
  (begin
    (asserts! (is-farmer tx-sender) err-not-member)
    (asserts! (is-farmer respondent) err-not-member)
    (asserts! (not (is-eq tx-sender respondent)) err-invalid-parameters)
    
    (let ((dispute-id (+ (var-get dispute-id-nonce) u1)))
      (map-set disputes dispute-id {
        complainant: tx-sender,
        respondent: respondent,
        dispute-type: dispute-type,
        description: description,
        evidence: evidence,
        status: "open",
        resolution: "",
        mediator: none
      })
      
      (var-set dispute-id-nonce dispute-id)
      
      (ok dispute-id)
    )
  )
)

;; Add funds to treasury
(define-public (contribute-to-treasury (amount uint))
  (begin
    (asserts! (> amount u0) err-invalid-parameters)
    
    ;; Transfer STX from user to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    ;; Update treasury balance
    (var-set treasury-balance (+ (var-get treasury-balance) amount))
    ;; Record transaction
    (record-treasury-transaction "contribution" amount none none "Treasury contribution")
    (ok amount)
  )
)

;; Emergency withdrawal (owner only)
(define-public (emergency-withdrawal (amount uint) (recipient principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= amount (var-get emergency-fund)) err-insufficient-funds)
    
    ;; Transfer from emergency fund
    (try! (as-contract (stx-transfer? amount tx-sender recipient)))
    (var-set emergency-fund (- (var-get emergency-fund) amount))
    
    ;; Record transaction
    (record-treasury-transaction "emergency_withdrawal" amount (some recipient) none "Emergency fund withdrawal")
    
    (ok amount)
  )
)

;; Read-only functions

;; Get farmer details
(define-read-only (get-farmer-details (farmer principal))
  (map-get? farmers farmer)
)

;; Get proposal details
(define-read-only (get-proposal-details (proposal-id uint))
  (map-get? proposals proposal-id)
)

;; Get vote details
(define-read-only (get-vote-details (proposal-id uint) (voter principal))
  (map-get? votes {proposal-id: proposal-id, voter: voter})
)

;; Check if address is a farmer
(define-read-only (is-farmer (address principal))
  (match (map-get? farmers address)
    farmer (get active farmer)
    false
  )
)

;; Get DAO statistics
(define-read-only (get-dao-stats)
  {
    total-members: (var-get total-members),
    premium-members: (var-get total-premium-members),
    total-proposals: (var-get proposal-id-nonce),
    treasury-balance: (var-get treasury-balance),
    emergency-fund: (var-get emergency-fund),
    total-voting-power: (calculate-total-voting-power)
  }
)

;; Get equipment request details
(define-read-only (get-equipment-request (proposal-id uint))
  (map-get? equipment-requests proposal-id)
)

;; Get dispute details
(define-read-only (get-dispute-details (dispute-id uint))
  (map-get? disputes dispute-id)
)

;; Get treasury transaction history
(define-read-only (get-treasury-transaction (transaction-id uint))
  (map-get? treasury-history transaction-id)
)

;; Private functions

;; Calculate voting power based on stake amount
(define-private (calculate-voting-power (stake-amount uint))
  (let
    (
      (base-power u1)
      (premium-bonus (if (>= stake-amount min-premium-stake) u2 u0))
      (stake-multiplier (/ stake-amount min-farmer-stake))
    )
    (+ base-power premium-bonus stake-multiplier)
  )
)

;; Calculate total voting power of all active farmers
(define-private (calculate-total-voting-power)
  ;; Simplified calculation - in production would iterate through all farmers
  ;; Estimate based on member count and average stake
  (+ (* (var-get total-members) u2) (* (var-get total-premium-members) u3))
)

;; Check if proposal type is valid
(define-private (is-valid-proposal-type (proposal-type (string-ascii 30)))
  (or
    (is-eq proposal-type "equipment_purchase")
    (or
      (is-eq proposal-type "fund_allocation")
      (or
        (is-eq proposal-type "policy_change")
        (or
          (is-eq proposal-type "member_management")
          (is-eq proposal-type "maintenance_fund")
        )
      )
    )
  )
)

;; Execute proposal action based on type
(define-private (execute-proposal-action (proposal (tuple (creator principal) (title (string-ascii 100)) (description (string-ascii 500)) (proposal-type (string-ascii 30)) (target (optional principal)) (amount uint) (start-height uint) (end-height uint) (yes-votes uint) (no-votes uint) (total-voters uint) (executed bool) (approved bool) (emergency bool))))
  (let
    (
      (proposal-type (get proposal-type proposal))
      (amount (get amount proposal))
      (target (get target proposal))
    )
    (if (is-eq proposal-type "fund_allocation")
      (match target
        recipient (begin
          (try! (as-contract (stx-transfer? amount tx-sender recipient)))
          (var-set treasury-balance (- (var-get treasury-balance) amount))
          (record-treasury-transaction "approved_allocation" amount (some recipient) (some (get start-height proposal)) "Approved fund allocation")
          (ok true)
        )
        (ok false)
      )
      (if (is-eq proposal-type "equipment_purchase")
        (begin
          ;; Reserve funds for equipment purchase
          (var-set treasury-balance (- (var-get treasury-balance) amount))
          (record-treasury-transaction "equipment_reserved" amount none (some (get start-height proposal)) "Equipment purchase approved")
          (ok true)
        )
        ;; For other proposal types, just record the execution
        (begin
          (record-treasury-transaction "governance_action" u0 none (some (get start-height proposal)) "Governance action executed")
          (ok true)
        )
      )
    )
  )
)

;; Record treasury transaction
(define-private (record-treasury-transaction (transaction-type (string-ascii 30)) (amount uint) (recipient (optional principal)) (proposal-id (optional uint)) (description (string-ascii 200)))
  (begin
    (let ((new-transaction-id (+ (var-get transaction-id-nonce) u1)))
      (map-set treasury-history new-transaction-id {
        transaction-type: transaction-type,
        amount: amount,
        recipient: recipient,
        proposal-id: proposal-id,
        block-height: stacks-block-height,
        description: description
      })
      (var-set transaction-id-nonce new-transaction-id)
      new-transaction-id
    )
  )
)

;; Get minimum of two uints
(define-private (min (a uint) (b uint))
  (if (<= a b) a b)
)

