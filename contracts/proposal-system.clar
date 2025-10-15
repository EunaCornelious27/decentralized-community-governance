;; Proposal System Contract
;; Manages community proposal submission, evaluation, voting, and implementation tracking

;; Error constants
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_PROPOSAL_NOT_FOUND (err u101))
(define-constant ERR_ALREADY_VOTED (err u102))
(define-constant ERR_VOTING_CLOSED (err u103))
(define-constant ERR_INSUFFICIENT_REPUTATION (err u104))
(define-constant ERR_PROPOSAL_NOT_ACTIVE (err u105))
(define-constant ERR_INVALID_PHASE (err u106))

;; Proposal status constants
(define-constant STATUS_SUBMITTED u0)
(define-constant STATUS_UNDER_REVIEW u1)
(define-constant STATUS_VOTING u2)
(define-constant STATUS_APPROVED u3)
(define-constant STATUS_REJECTED u4)
(define-constant STATUS_IMPLEMENTED u5)

;; Voting constants
(define-constant VOTE_FOR u1)
(define-constant VOTE_AGAINST u0)
(define-constant MIN_REPUTATION_TO_PROPOSE u100)
(define-constant VOTING_PERIOD u1008) ;; ~7 days in blocks

;; Data variables
(define-data-var proposal-counter uint u0)
(define-data-var contract-owner principal tx-sender)

;; Community member data
(define-map community-members principal {
    reputation: uint,
    proposals-submitted: uint,
    votes-cast: uint,
    registration-block: uint
})

;; Proposal data structure
(define-map proposals uint {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    category: (string-ascii 50),
    budget-requested: uint,
    status: uint,
    submission-block: uint,
    voting-start-block: uint,
    voting-end-block: uint,
    votes-for: uint,
    votes-against: uint,
    total-voters: uint,
    implementation-deadline: uint
})

;; Track individual votes
(define-map proposal-votes { proposal-id: uint, voter: principal } {
    vote: uint,
    vote-block: uint,
    vote-weight: uint
})

;; Track proposal reviews
(define-map proposal-reviews { proposal-id: uint, reviewer: principal } {
    score: uint,
    comments: (string-ascii 200),
    review-block: uint
})

;; Implementation tracking
(define-map proposal-implementation uint {
    start-block: uint,
    progress-percentage: uint,
    status-updates: (list 5 (string-ascii 100)),
    completed-block: (optional uint),
    impact-metrics: uint
})

;; Register as community member
(define-public (register-member)
    (let ((existing-member (map-get? community-members tx-sender)))
        (if (is-some existing-member)
            (err u107) ;; Already registered
            (begin
                (map-set community-members tx-sender {
                    reputation: u50, ;; Starting reputation
                    proposals-submitted: u0,
                    votes-cast: u0,
                    registration-block: stacks-block-height
                })
                (ok true)
            )
        )
    )
)

;; Submit a new proposal
(define-public (submit-proposal (title (string-ascii 100)) (description (string-ascii 500)) (category (string-ascii 50)) (budget uint))
    (let (
        (member-data (unwrap! (map-get? community-members tx-sender) ERR_NOT_AUTHORIZED))
        (proposal-id (+ (var-get proposal-counter) u1))
    )
        (asserts! (>= (get reputation member-data) MIN_REPUTATION_TO_PROPOSE) ERR_INSUFFICIENT_REPUTATION)
        
        ;; Create new proposal
        (map-set proposals proposal-id {
            proposer: tx-sender,
            title: title,
            description: description,
            category: category,
            budget-requested: budget,
            status: STATUS_SUBMITTED,
            submission-block: stacks-block-height,
            voting-start-block: u0,
            voting-end-block: u0,
            votes-for: u0,
            votes-against: u0,
            total-voters: u0,
            implementation-deadline: u0
        })
        
        ;; Update member stats
        (map-set community-members tx-sender (merge member-data {
            proposals-submitted: (+ (get proposals-submitted member-data) u1),
            reputation: (+ (get reputation member-data) u10)
        }))
        
        ;; Increment counter
        (var-set proposal-counter proposal-id)
        (ok proposal-id)
    )
)

;; Start voting phase for a proposal
(define-public (start-voting (proposal-id uint))
    (let ((proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND)))
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_NOT_AUTHORIZED)
        (asserts! (is-eq (get status proposal) STATUS_UNDER_REVIEW) ERR_INVALID_PHASE)
        
        (map-set proposals proposal-id (merge proposal {
            status: STATUS_VOTING,
            voting-start-block: stacks-block-height,
            voting-end-block: (+ stacks-block-height VOTING_PERIOD)
        }))
        (ok true)
    )
)

;; Cast vote on a proposal
(define-public (cast-vote (proposal-id uint) (vote uint))
    (let (
        (proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
        (member-data (unwrap! (map-get? community-members tx-sender) ERR_NOT_AUTHORIZED))
        (existing-vote (map-get? proposal-votes { proposal-id: proposal-id, voter: tx-sender }))
    )
        (asserts! (is-eq (get status proposal) STATUS_VOTING) ERR_PROPOSAL_NOT_ACTIVE)
        (asserts! (<= stacks-block-height (get voting-end-block proposal)) ERR_VOTING_CLOSED)
        (asserts! (is-none existing-vote) ERR_ALREADY_VOTED)
        (asserts! (or (is-eq vote VOTE_FOR) (is-eq vote VOTE_AGAINST)) (err u108))
        
        ;; Record vote
        (map-set proposal-votes { proposal-id: proposal-id, voter: tx-sender } {
            vote: vote,
            vote-block: stacks-block-height,
            vote-weight: (get reputation member-data)
        })
        
        ;; Update proposal vote counts
        (if (is-eq vote VOTE_FOR)
            (map-set proposals proposal-id (merge proposal {
                votes-for: (+ (get votes-for proposal) (get reputation member-data)),
                total-voters: (+ (get total-voters proposal) u1)
            }))
            (map-set proposals proposal-id (merge proposal {
                votes-against: (+ (get votes-against proposal) (get reputation member-data)),
                total-voters: (+ (get total-voters proposal) u1)
            }))
        )
        
        ;; Update member stats
        (map-set community-members tx-sender (merge member-data {
            votes-cast: (+ (get votes-cast member-data) u1),
            reputation: (+ (get reputation member-data) u5)
        }))
        
        (ok true)
    )
)

;; Finalize voting and determine outcome
(define-public (finalize-voting (proposal-id uint))
    (let ((proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND)))
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_NOT_AUTHORIZED)
        (asserts! (is-eq (get status proposal) STATUS_VOTING) ERR_INVALID_PHASE)
        (asserts! (> stacks-block-height (get voting-end-block proposal)) ERR_VOTING_CLOSED)
        
        (let (
            (votes-for (get votes-for proposal))
            (votes-against (get votes-against proposal))
            (new-status (if (> votes-for votes-against) STATUS_APPROVED STATUS_REJECTED))
        )
            (map-set proposals proposal-id (merge proposal {
                status: new-status,
                implementation-deadline: (if (is-eq new-status STATUS_APPROVED) 
                                            (+ stacks-block-height u4320) ;; ~30 days
                                            u0)
            }))
            
            ;; Initialize implementation tracking if approved
            (if (is-eq new-status STATUS_APPROVED)
                (map-set proposal-implementation proposal-id {
                    start-block: stacks-block-height,
                    progress-percentage: u0,
                    status-updates: (list),
                    completed-block: none,
                    impact-metrics: u0
                })
                true
            )
            
            (ok new-status)
        )
    )
)

;; Update implementation progress
(define-public (update-implementation (proposal-id uint) (progress uint) (update-text (string-ascii 100)))
    (let (
        (proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
        (implementation (unwrap! (map-get? proposal-implementation proposal-id) ERR_PROPOSAL_NOT_FOUND))
    )
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_NOT_AUTHORIZED)
        (asserts! (is-eq (get status proposal) STATUS_APPROVED) ERR_INVALID_PHASE)
        (asserts! (<= progress u100) (err u109))
        
        (let ((current-updates (get status-updates implementation)))
            (map-set proposal-implementation proposal-id (merge implementation {
                progress-percentage: progress,
                status-updates: (unwrap! (as-max-len? (append current-updates update-text) u5) (err u110))
            }))
            
            ;; Mark as implemented if 100% complete
            (if (is-eq progress u100)
                (begin
                    (map-set proposals proposal-id (merge proposal { status: STATUS_IMPLEMENTED }))
                    (map-set proposal-implementation proposal-id (merge 
                        (unwrap! (map-get? proposal-implementation proposal-id) ERR_PROPOSAL_NOT_FOUND)
                        { completed-block: (some stacks-block-height) }
                    ))
                    (ok true)
                )
                (ok true)
            )
        )
    )
)

;; Read-only functions

;; Get proposal details
(define-read-only (get-proposal (proposal-id uint))
    (map-get? proposals proposal-id)
)

;; Get member information
(define-read-only (get-member (member principal))
    (map-get? community-members member)
)

;; Get vote information
(define-read-only (get-vote (proposal-id uint) (voter principal))
    (map-get? proposal-votes { proposal-id: proposal-id, voter: voter })
)

;; Get implementation status
(define-read-only (get-implementation (proposal-id uint))
    (map-get? proposal-implementation proposal-id)
)

;; Get current proposal counter
(define-read-only (get-proposal-count)
    (var-get proposal-counter)
)

;; Check if member can propose
(define-read-only (can-propose (member principal))
    (match (map-get? community-members member)
        member-data (>= (get reputation member-data) MIN_REPUTATION_TO_PROPOSE)
        false
    )
)

