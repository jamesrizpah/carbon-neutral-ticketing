;; Carbon Neutral Event Ticketing Smart Contract
;; A ticketing platform that automatically offsets carbon emissions through token mechanisms

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-price (err u103))
(define-constant err-sold-out (err u104))
(define-constant err-invalid-status (err u105))
(define-constant err-insufficient-payment (err u106))
(define-constant err-ticket-used (err u107))
(define-constant err-refund-failed (err u108))
(define-constant err-invalid-amount (err u109))
(define-constant err-insufficient-balance (err u110))
(define-constant err-transfer-failed (err u111))
(define-constant err-already-exists (err u112))
(define-constant err-invalid-carbon-rate (err u113))
(define-constant err-event-not-active (err u114))
(define-constant err-withdrawal-failed (err u115))

;; Event status constants
(define-constant status-active u1)
(define-constant status-paused u2)
(define-constant status-completed u3)
(define-constant status-cancelled u4)

;; Data Variables
(define-data-var event-nonce uint u0)
(define-data-var ticket-nonce uint u0)
(define-data-var total-carbon-tokens uint u0)
(define-data-var platform-fee-percentage uint u2)

;; Data Maps

;; Event storage with comprehensive details
(define-map events
  uint
  {
    organizer: principal,
    event-name: (string-ascii 100),
    event-location: (string-ascii 100),
    event-date: uint,
    ticket-price: uint,
    carbon-offset-amount: uint,
    total-capacity: uint,
    tickets-sold: uint,
    estimated-emissions: uint,
    status: uint,
    revenue-collected: uint,
    carbon-funds-collected: uint,
    created-at: uint,
    updated-at: uint
  }
)

;; Ticket ownership and details
(define-map tickets
  uint
  {
    event-id: uint,
    owner: principal,
    purchase-price: uint,
    carbon-contribution: uint,
    purchased-at: uint,
    used: bool,
    used-at: uint
  }
)

;; User ticket ownership mapping
(define-map user-tickets
  { user: principal, ticket-id: uint }
  bool
)

;; Event ticket ownership tracking
(define-map event-ticket-ids
  { event-id: uint, ticket-id: uint }
  bool
)

;; Carbon token balances
(define-map carbon-balances
  principal
  uint
)

;; Event-specific carbon token allocations
(define-map event-carbon-allocations
  uint
  uint
)

;; Carbon token burn history
(define-map carbon-burns
  { event-id: uint, burn-id: uint }
  {
    amount: uint,
    burned-at: uint,
    burned-by: principal
  }
)

(define-map event-burn-nonce uint uint)

;; Read-only functions

(define-read-only (get-event (event-id uint))
  (map-get? events event-id)
)

(define-read-only (get-ticket (ticket-id uint))
  (map-get? tickets ticket-id)
)

(define-read-only (get-carbon-balance (user principal))
  (default-to u0 (map-get? carbon-balances user))
)

(define-read-only (get-event-carbon-allocation (event-id uint))
  (default-to u0 (map-get? event-carbon-allocations event-id))
)

(define-read-only (get-total-carbon-supply)
  (var-get total-carbon-tokens)
)

(define-read-only (owns-ticket (user principal) (ticket-id uint))
  (default-to false (map-get? user-tickets { user: user, ticket-id: ticket-id }))
)

(define-read-only (calculate-offset-progress (event-id uint))
  (match (map-get? events event-id)
    event-data
    (let
      (
        (emissions (get estimated-emissions event-data))
        (allocation (get-event-carbon-allocation event-id))
      )
      (if (> emissions u0)
        (ok { emissions: emissions, offset: allocation, percentage: (/ (* allocation u100) emissions) })
        (ok { emissions: u0, offset: u0, percentage: u0 })
      )
    )
    err-not-found
  )
)

(define-read-only (get-event-revenue (event-id uint))
  (match (map-get? events event-id)
    event-data
    (ok {
      revenue: (get revenue-collected event-data),
      carbon-funds: (get carbon-funds-collected event-data)
    })
    err-not-found
  )
)

(define-read-only (get-platform-fee-rate)
  (ok (var-get platform-fee-percentage))
)

;; Public functions

;; Create a new event
(define-public (create-event
    (event-name (string-ascii 100))
    (event-location (string-ascii 100))
    (event-date uint)
    (ticket-price uint)
    (carbon-offset-amount uint)
    (total-capacity uint)
    (estimated-emissions uint)
  )
  (let
    (
      (event-id (+ (var-get event-nonce) u1))
      (current-time burn-block-height)
    )
    (asserts! (> ticket-price u0) err-invalid-price)
    (asserts! (> carbon-offset-amount u0) err-invalid-carbon-rate)
    (asserts! (> total-capacity u0) err-invalid-amount)
    (asserts! (> estimated-emissions u0) err-invalid-amount)
    
    (map-set events event-id {
      organizer: tx-sender,
      event-name: event-name,
      event-location: event-location,
      event-date: event-date,
      ticket-price: ticket-price,
      carbon-offset-amount: carbon-offset-amount,
      total-capacity: total-capacity,
      tickets-sold: u0,
      estimated-emissions: estimated-emissions,
      status: status-active,
      revenue-collected: u0,
      carbon-funds-collected: u0,
      created-at: current-time,
      updated-at: current-time
    })
    
    (var-set event-nonce event-id)
    (ok event-id)
  )
)

;; Purchase a ticket
(define-public (purchase-ticket (event-id uint))
  (let
    (
      (event (unwrap! (map-get? events event-id) err-not-found))
      (ticket-id (+ (var-get ticket-nonce) u1))
      (total-price (+ (get ticket-price event) (get carbon-offset-amount event)))
      (current-time burn-block-height)
    )
    (asserts! (is-eq (get status event) status-active) err-event-not-active)
    (asserts! (< (get tickets-sold event) (get total-capacity event)) err-sold-out)
    
    ;; Transfer payment
    (try! (stx-transfer? total-price tx-sender (as-contract tx-sender)))
    
    ;; Create ticket
    (map-set tickets ticket-id {
      event-id: event-id,
      owner: tx-sender,
      purchase-price: (get ticket-price event),
      carbon-contribution: (get carbon-offset-amount event),
      purchased-at: current-time,
      used: false,
      used-at: u0
    })
    
    ;; Track ticket ownership
    (map-set user-tickets { user: tx-sender, ticket-id: ticket-id } true)
    (map-set event-ticket-ids { event-id: event-id, ticket-id: ticket-id } true)
    
    ;; Update event financials
    (map-set events event-id
      (merge event {
        tickets-sold: (+ (get tickets-sold event) u1),
        revenue-collected: (+ (get revenue-collected event) (get ticket-price event)),
        carbon-funds-collected: (+ (get carbon-funds-collected event) (get carbon-offset-amount event)),
        updated-at: current-time
      })
    )
    
    ;; Mint carbon tokens
    (unwrap! (mint-carbon-tokens-internal tx-sender (get carbon-offset-amount event) event-id) err-transfer-failed)
    
    (var-set ticket-nonce ticket-id)
    (ok ticket-id)
  )
)

;; Transfer ticket to another user
(define-public (transfer-ticket (ticket-id uint) (recipient principal))
  (let
    (
      (ticket (unwrap! (map-get? tickets ticket-id) err-not-found))
    )
    (asserts! (is-eq (get owner ticket) tx-sender) err-unauthorized)
    (asserts! (not (get used ticket)) err-ticket-used)
    
    ;; Update ownership
    (map-set tickets ticket-id (merge ticket { owner: recipient }))
    (map-delete user-tickets { user: tx-sender, ticket-id: ticket-id })
    (map-set user-tickets { user: recipient, ticket-id: ticket-id } true)
    
    (ok true)
  )
)

;; Refund a ticket
(define-public (refund-ticket (ticket-id uint))
  (let
    (
      (ticket (unwrap! (map-get? tickets ticket-id) err-not-found))
      (event (unwrap! (map-get? events (get event-id ticket)) err-not-found))
      (refund-amount (+ (get purchase-price ticket) (get carbon-contribution ticket)))
    )
    (asserts! (is-eq (get owner ticket) tx-sender) err-unauthorized)
    (asserts! (not (get used ticket)) err-ticket-used)
    (asserts! (not (is-eq (get status event) status-completed)) err-invalid-status)
    
    ;; Transfer refund
    (try! (as-contract (stx-transfer? refund-amount tx-sender (get owner ticket))))
    
    ;; Burn carbon tokens
    (try! (burn-carbon-tokens-internal tx-sender (get carbon-contribution ticket)))
    
    ;; Update event
    (map-set events (get event-id ticket)
      (merge event {
        tickets-sold: (- (get tickets-sold event) u1),
        revenue-collected: (- (get revenue-collected event) (get purchase-price ticket)),
        carbon-funds-collected: (- (get carbon-funds-collected event) (get carbon-contribution ticket)),
        updated-at: burn-block-height
      })
    )
    
    ;; Delete ticket
    (map-delete tickets ticket-id)
    (map-delete user-tickets { user: tx-sender, ticket-id: ticket-id })
    
    (ok true)
  )
)

;; Mark ticket as used (attendance)
(define-public (mark-attendance (ticket-id uint))
  (let
    (
      (ticket (unwrap! (map-get? tickets ticket-id) err-not-found))
      (event (unwrap! (map-get? events (get event-id ticket)) err-not-found))
    )
    (asserts! (is-eq (get organizer event) tx-sender) err-unauthorized)
    (asserts! (not (get used ticket)) err-ticket-used)
    
    (map-set tickets ticket-id
      (merge ticket {
        used: true,
        used-at: burn-block-height
      })
    )
    
    (ok true)
  )
)

;; Update event status
(define-public (update-event-status (event-id uint) (new-status uint))
  (let
    (
      (event (unwrap! (map-get? events event-id) err-not-found))
    )
    (asserts! (is-eq (get organizer event) tx-sender) err-unauthorized)
    (asserts! (or (is-eq new-status status-active)
                  (is-eq new-status status-paused)
                  (is-eq new-status status-completed)
                  (is-eq new-status status-cancelled)) err-invalid-status)
    
    (map-set events event-id
      (merge event {
        status: new-status,
        updated-at: burn-block-height
      })
    )
    
    (ok true)
  )
)

;; Withdraw event revenue
(define-public (withdraw-revenue (event-id uint) (amount uint))
  (let
    (
      (event (unwrap! (map-get? events event-id) err-not-found))
    )
    (asserts! (is-eq (get organizer event) tx-sender) err-unauthorized)
    (asserts! (<= amount (get revenue-collected event)) err-insufficient-balance)
    (asserts! (> amount u0) err-invalid-amount)
    
    ;; Calculate platform fee
    (let
      (
        (platform-fee (/ (* amount (var-get platform-fee-percentage)) u100))
        (organizer-amount (- amount platform-fee))
      )
      ;; Transfer to organizer
      (try! (as-contract (stx-transfer? organizer-amount tx-sender (get organizer event))))
      
      ;; Transfer platform fee to contract owner
      (try! (as-contract (stx-transfer? platform-fee tx-sender contract-owner)))
      
      ;; Update event revenue
      (map-set events event-id
        (merge event {
          revenue-collected: (- (get revenue-collected event) amount),
          updated-at: burn-block-height
        })
      )
      
      (ok organizer-amount)
    )
  )
)

;; Withdraw carbon funds for offset purchases
(define-public (withdraw-carbon-funds (event-id uint) (amount uint))
  (let
    (
      (event (unwrap! (map-get? events event-id) err-not-found))
    )
    (asserts! (is-eq (get organizer event) tx-sender) err-unauthorized)
    (asserts! (<= amount (get carbon-funds-collected event)) err-insufficient-balance)
    (asserts! (> amount u0) err-invalid-amount)
    
    ;; Transfer carbon funds
    (try! (as-contract (stx-transfer? amount tx-sender (get organizer event))))
    
    ;; Update carbon funds
    (map-set events event-id
      (merge event {
        carbon-funds-collected: (- (get carbon-funds-collected event) amount),
        updated-at: burn-block-height
      })
    )
    
    (ok amount)
  )
)

;; Burn carbon tokens after offset completion
(define-public (burn-carbon-tokens-for-event (event-id uint) (amount uint))
  (let
    (
      (event (unwrap! (map-get? events event-id) err-not-found))
      (burn-id (+ (default-to u0 (map-get? event-burn-nonce event-id)) u1))
    )
    (asserts! (is-eq (get organizer event) tx-sender) err-unauthorized)
    (asserts! (> amount u0) err-invalid-amount)
    
    ;; Burn tokens from organizer
    (try! (burn-carbon-tokens-internal tx-sender amount))
    
    ;; Record burn
    (map-set carbon-burns { event-id: event-id, burn-id: burn-id } {
      amount: amount,
      burned-at: burn-block-height,
      burned-by: tx-sender
    })
    
    (map-set event-burn-nonce event-id burn-id)
    
    (ok burn-id)
  )
)

;; Update carbon offset rate for event
(define-public (update-carbon-rate (event-id uint) (new-rate uint))
  (let
    (
      (event (unwrap! (map-get? events event-id) err-not-found))
    )
    (asserts! (is-eq (get organizer event) tx-sender) err-unauthorized)
    (asserts! (> new-rate u0) err-invalid-carbon-rate)
    (asserts! (is-eq (get tickets-sold event) u0) err-invalid-status)
    
    (map-set events event-id
      (merge event {
        carbon-offset-amount: new-rate,
        updated-at: burn-block-height
      })
    )
    
    (ok true)
  )
)

;; Internal helper functions

(define-private (mint-carbon-tokens-internal (recipient principal) (amount uint) (event-id uint))
  (let
    (
      (current-balance (get-carbon-balance recipient))
      (current-allocation (get-event-carbon-allocation event-id))
    )
    (map-set carbon-balances recipient (+ current-balance amount))
    (map-set event-carbon-allocations event-id (+ current-allocation amount))
    (var-set total-carbon-tokens (+ (var-get total-carbon-tokens) amount))
    (ok true)
  )
)

(define-private (burn-carbon-tokens-internal (holder principal) (amount uint))
  (let
    (
      (current-balance (get-carbon-balance holder))
    )
    (asserts! (>= current-balance amount) err-insufficient-balance)
    (map-set carbon-balances holder (- current-balance amount))
    (var-set total-carbon-tokens (- (var-get total-carbon-tokens) amount))
    (ok true)
  )
)

;; title: carbon-ticketing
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

