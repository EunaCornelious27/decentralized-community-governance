;; Budget Allocation Contract
;; Manages community budget distribution through democratic decision-making processes

;; Error constants
(define-constant ERR_NOT_AUTHORIZED (err u200))
(define-constant ERR_BUDGET_NOT_FOUND (err u201))
(define-constant ERR_INSUFFICIENT_FUNDS (err u202))
(define-constant ERR_BUDGET_LOCKED (err u203))
(define-constant ERR_INVALID_AMOUNT (err u204))
(define-constant ERR_PROJECT_NOT_FOUND (err u205))
(define-constant ERR_PROJECT_NOT_APPROVED (err u206))
(define-constant ERR_ALREADY_FUNDED (err u207))

;; Budget status constants
(define-constant BUDGET_PROPOSED u0)
(define-constant BUDGET_APPROVED u1)
(define-constant BUDGET_ACTIVE u2)
(define-constant BUDGET_COMPLETED u3)
(define-constant BUDGET_EXPIRED u4)

;; Project status constants
(define-constant PROJECT_PENDING u0)
(define-constant PROJECT_APPROVED u1)
(define-constant PROJECT_FUNDED u2)
(define-constant PROJECT_COMPLETED u3)
(define-constant PROJECT_CANCELLED u4)

;; Financial constants
(define-constant MIN_BUDGET_AMOUNT u1000000) ;; 1 STX minimum
(define-constant MAX_PROJECT_ALLOCATION u10000000) ;; 10 STX maximum per project
(define-constant BUDGET_PERIOD_BLOCKS u52560) ;; ~365 days

;; Data variables
(define-data-var budget-counter uint u0)
(define-data-var project-counter uint u0)
(define-data-var contract-owner principal tx-sender)
(define-data-var total-community-funds uint u0)

;; Budget periods data structure
(define-map budget-periods uint {
    title: (string-ascii 100),
    description: (string-ascii 300),
    total-amount: uint,
    allocated-amount: uint,
    remaining-amount: uint,
    status: uint,
    start-block: uint,
    end-block: uint,
    proposer: principal,
    approval-votes: uint,
    rejection-votes: uint
})

;; Project funding requests
(define-map funding-projects uint {
    title: (string-ascii 100),
    description: (string-ascii 400),
    category: (string-ascii 50),
    requested-amount: uint,
    approved-amount: uint,
    status: uint,
    proposer: principal,
    budget-period-id: uint,
    submission-block: uint,
    approval-block: (optional uint),
    completion-block: (optional uint),
    impact-score: uint
})

;; Budget votes tracking
(define-map budget-votes { budget-id: uint, voter: principal } {
    vote: uint, ;; 1 for approve, 0 for reject
    vote-block: uint,
    voting-power: uint
})

;; Project funding votes
(define-map project-votes { project-id: uint, voter: principal } {
    vote: uint,
    vote-block: uint,
    voting-power: uint
})

;; Spending transactions ledger
(define-map spending-ledger uint {
    project-id: uint,
    amount: uint,
    recipient: principal,
    purpose: (string-ascii 200),
    transaction-block: uint,
    approver: principal
})

;; Impact measurement tracking
(define-map project-impact uint {
    project-id: uint,
    beneficiaries-count: uint,
    satisfaction-score: uint,
    completion-percentage: uint,
    cost-effectiveness: uint,
    long-term-impact: uint
})

;; Fund audit trail
(define-map audit-trail uint {
    budget-id: uint,
    action-type: (string-ascii 50), ;; "allocation", "transfer", "refund"
    amount: uint,
    from-account: (optional principal),
    to-account: (optional principal),
    transaction-block: uint,
    notes: (string-ascii 200)
})

;; Deposit funds to community treasury
(define-public (deposit-funds (amount uint))
    (begin
        (asserts! (> amount u0) ERR_INVALID_AMOUNT)
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        (var-set total-community-funds (+ (var-get total-community-funds) amount))
        (ok amount)
    )
)

;; Propose new budget period
(define-public (propose-budget (title (string-ascii 100)) (description (string-ascii 300)) (amount uint))
    (let ((budget-id (+ (var-get budget-counter) u1)))
        (asserts! (>= amount MIN_BUDGET_AMOUNT) ERR_INVALID_AMOUNT)
        (asserts! (<= amount (var-get total-community-funds)) ERR_INSUFFICIENT_FUNDS)
        
        (map-set budget-periods budget-id {
            title: title,
            description: description,
            total-amount: amount,
            allocated-amount: u0,
            remaining-amount: amount,
            status: BUDGET_PROPOSED,
            start-block: u0,
            end-block: u0,
            proposer: tx-sender,
            approval-votes: u0,
            rejection-votes: u0
        })
        
        (var-set budget-counter budget-id)
        (ok budget-id)
    )
)

;; Vote on budget proposal
(define-public (vote-budget (budget-id uint) (vote uint))
    (let (
        (budget (unwrap! (map-get? budget-periods budget-id) ERR_BUDGET_NOT_FOUND))
        (existing-vote (map-get? budget-votes { budget-id: budget-id, voter: tx-sender }))
        (voting-power u100) ;; Could be based on reputation or stake
    )
        (asserts! (is-eq (get status budget) BUDGET_PROPOSED) ERR_BUDGET_LOCKED)
        (asserts! (is-none existing-vote) (err u208)) ;; Already voted
        (asserts! (or (is-eq vote u1) (is-eq vote u0)) (err u209)) ;; Invalid vote
        
        ;; Record vote
        (map-set budget-votes { budget-id: budget-id, voter: tx-sender } {
            vote: vote,
            vote-block: stacks-block-height,
            voting-power: voting-power
        })
        
        ;; Update budget vote counts
        (if (is-eq vote u1)
            (map-set budget-periods budget-id (merge budget {
                approval-votes: (+ (get approval-votes budget) voting-power)
            }))
            (map-set budget-periods budget-id (merge budget {
                rejection-votes: (+ (get rejection-votes budget) voting-power)
            }))
        )
        
        (ok true)
    )
)

;; Approve budget and make it active
(define-public (approve-budget (budget-id uint))
    (let ((budget (unwrap! (map-get? budget-periods budget-id) ERR_BUDGET_NOT_FOUND)))
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_NOT_AUTHORIZED)
        (asserts! (is-eq (get status budget) BUDGET_PROPOSED) ERR_BUDGET_LOCKED)
        (asserts! (> (get approval-votes budget) (get rejection-votes budget)) (err u210))
        
        (map-set budget-periods budget-id (merge budget {
            status: BUDGET_ACTIVE,
            start-block: stacks-block-height,
            end-block: (+ stacks-block-height BUDGET_PERIOD_BLOCKS)
        }))
        
        (ok true)
    )
)

;; Submit project funding request
(define-public (request-funding (title (string-ascii 100)) (description (string-ascii 400)) (category (string-ascii 50)) (amount uint) (budget-id uint))
    (let (
        (project-id (+ (var-get project-counter) u1))
        (budget (unwrap! (map-get? budget-periods budget-id) ERR_BUDGET_NOT_FOUND))
    )
        (asserts! (is-eq (get status budget) BUDGET_ACTIVE) ERR_BUDGET_LOCKED)
        (asserts! (> amount u0) ERR_INVALID_AMOUNT)
        (asserts! (<= amount MAX_PROJECT_ALLOCATION) ERR_INVALID_AMOUNT)
        (asserts! (<= amount (get remaining-amount budget)) ERR_INSUFFICIENT_FUNDS)
        
        (map-set funding-projects project-id {
            title: title,
            description: description,
            category: category,
            requested-amount: amount,
            approved-amount: u0,
            status: PROJECT_PENDING,
            proposer: tx-sender,
            budget-period-id: budget-id,
            submission-block: stacks-block-height,
            approval-block: none,
            completion-block: none,
            impact-score: u0
        })
        
        (var-set project-counter project-id)
        (ok project-id)
    )
)

;; Vote on project funding
(define-public (vote-project (project-id uint) (vote uint))
    (let (
        (project (unwrap! (map-get? funding-projects project-id) ERR_PROJECT_NOT_FOUND))
        (existing-vote (map-get? project-votes { project-id: project-id, voter: tx-sender }))
        (voting-power u100)
    )
        (asserts! (is-eq (get status project) PROJECT_PENDING) (err u211))
        (asserts! (is-none existing-vote) (err u212)) ;; Already voted
        (asserts! (or (is-eq vote u1) (is-eq vote u0)) (err u213)) ;; Invalid vote
        
        (map-set project-votes { project-id: project-id, voter: tx-sender } {
            vote: vote,
            vote-block: stacks-block-height,
            voting-power: voting-power
        })
        
        (ok true)
    )
)

;; Approve project funding
(define-public (approve-project-funding (project-id uint) (approved-amount uint))
    (let (
        (project (unwrap! (map-get? funding-projects project-id) ERR_PROJECT_NOT_FOUND))
        (budget (unwrap! (map-get? budget-periods (get budget-period-id project)) ERR_BUDGET_NOT_FOUND))
    )
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_NOT_AUTHORIZED)
        (asserts! (is-eq (get status project) PROJECT_PENDING) (err u214))
        (asserts! (<= approved-amount (get requested-amount project)) ERR_INVALID_AMOUNT)
        (asserts! (<= approved-amount (get remaining-amount budget)) ERR_INSUFFICIENT_FUNDS)
        
        ;; Update project status
        (map-set funding-projects project-id (merge project {
            status: PROJECT_APPROVED,
            approved-amount: approved-amount,
            approval-block: (some stacks-block-height)
        }))
        
        ;; Update budget allocation
        (map-set budget-periods (get budget-period-id project) (merge budget {
            allocated-amount: (+ (get allocated-amount budget) approved-amount),
            remaining-amount: (- (get remaining-amount budget) approved-amount)
        }))
        
        (ok true)
    )
)

;; Disburse funds to approved project
(define-public (disburse-funds (project-id uint))
    (let ((project (unwrap! (map-get? funding-projects project-id) ERR_PROJECT_NOT_FOUND)))
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_NOT_AUTHORIZED)
        (asserts! (is-eq (get status project) PROJECT_APPROVED) ERR_PROJECT_NOT_APPROVED)
        
        ;; Transfer funds
        (try! (as-contract (stx-transfer? (get approved-amount project) tx-sender (get proposer project))))
        
        ;; Update project status
        (map-set funding-projects project-id (merge project {
            status: PROJECT_FUNDED
        }))
        
        ;; Update total community funds
        (var-set total-community-funds (- (var-get total-community-funds) (get approved-amount project)))
        
        (ok (get approved-amount project))
    )
)

;; Record project impact metrics
(define-public (record-impact (project-id uint) (beneficiaries uint) (satisfaction uint) (completion uint))
    (let ((project (unwrap! (map-get? funding-projects project-id) ERR_PROJECT_NOT_FOUND)))
        (asserts! (is-eq tx-sender (get proposer project)) ERR_NOT_AUTHORIZED)
        (asserts! (is-eq (get status project) PROJECT_FUNDED) (err u215))
        
        (map-set project-impact project-id {
            project-id: project-id,
            beneficiaries-count: beneficiaries,
            satisfaction-score: satisfaction,
            completion-percentage: completion,
            cost-effectiveness: (/ (* completion u100) (get approved-amount project)),
            long-term-impact: u0 ;; To be updated later
        })
        
        ;; Mark as completed if 100%
        (if (is-eq completion u100)
            (map-set funding-projects project-id (merge project {
                status: PROJECT_COMPLETED,
                completion-block: (some stacks-block-height)
            }))
            true
        )
        
        (ok true)
    )
)

;; Read-only functions

;; Get budget period details
(define-read-only (get-budget (budget-id uint))
    (map-get? budget-periods budget-id)
)

;; Get project details
(define-read-only (get-project (project-id uint))
    (map-get? funding-projects project-id)
)

;; Get project impact metrics
(define-read-only (get-project-impact (project-id uint))
    (map-get? project-impact project-id)
)

;; Get total community funds
(define-read-only (get-total-funds)
    (var-get total-community-funds)
)

;; Get budget vote
(define-read-only (get-budget-vote (budget-id uint) (voter principal))
    (map-get? budget-votes { budget-id: budget-id, voter: voter })
)

;; Get project vote
(define-read-only (get-project-vote (project-id uint) (voter principal))
    (map-get? project-votes { project-id: project-id, voter: voter })
)

;; Get budget counter
(define-read-only (get-budget-count)
    (var-get budget-counter)
)

;; Get project counter
(define-read-only (get-project-count)
    (var-get project-counter)
)

