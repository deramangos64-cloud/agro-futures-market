;; Agricultural Produce Futures Market Contract
;; Enables farmers to hedge crop prices through tokenized futures contracts

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-insufficient-collateral (err u105))
(define-constant err-contract-not-mature (err u106))
(define-constant err-already-settled (err u107))
(define-constant err-already-purchased (err u108))
(define-constant err-invalid-crop-type (err u109))
(define-constant err-invalid-maturity (err u110))
(define-constant err-cannot-cancel (err u111))
(define-constant err-insufficient-funds (err u112))

;; Crop type constants
(define-constant crop-wheat u1)
(define-constant crop-corn u2)
(define-constant crop-soybeans u3)
(define-constant crop-rice u4)
(define-constant crop-cotton u5)
(define-constant crop-coffee u6)
(define-constant crop-sugar u7)
(define-constant crop-barley u8)

;; Minimum collateral percentage (20%)
(define-constant min-collateral-percent u20)

;; Data Variables
(define-data-var contract-counter uint u0)
(define-data-var platform-fee-percent uint u2)
(define-data-var total-volume uint u0)
(define-data-var total-settled-contracts uint u0)

;; Data Maps
(define-map futures-contracts
  uint
  {
    farmer: principal,
    buyer: (optional principal),
    crop-type: uint,
    quantity: uint,
    strike-price: uint,
    maturity-block: uint,
    collateral-amount: uint,
    buyer-payment: uint,
    is-settled: bool,
    is-active: bool,
    settlement-price: uint,
    created-at: uint
  }
)

(define-map farmer-contracts
  principal
  (list 100 uint)
)

(define-map buyer-contracts
  principal
  (list 100 uint)
)

(define-map crop-market-data
  uint
  {
    total-contracts: uint,
    total-quantity: uint,
    average-price: uint,
    active-contracts: uint
  }
)

(define-map user-collateral-balance
  principal
  uint
)

(define-map contract-settlements
  uint
  {
    settled-by: principal,
    settlement-block: uint,
    farmer-payout: uint,
    buyer-payout: uint
  }
)

;; Private Functions

(define-private (is-valid-crop-type (crop-type uint))
  (and (>= crop-type crop-wheat) (<= crop-type crop-barley))
)

(define-private (calculate-collateral (quantity uint) (strike-price uint))
  (let
    (
      (total-value (* quantity strike-price))
      (collateral (* total-value min-collateral-percent))
    )
    (/ collateral u100)
  )
)

(define-private (calculate-platform-fee (amount uint))
  (let
    (
      (fee (* amount (var-get platform-fee-percent)))
    )
    (/ fee u100)
  )
)

(define-private (add-to-farmer-contracts (farmer principal) (contract-id uint))
  (let
    (
      (current-contracts (default-to (list) (map-get? farmer-contracts farmer)))
    )
    (map-set farmer-contracts farmer (unwrap! (as-max-len? (append current-contracts contract-id) u100) false))
  )
)

(define-private (add-to-buyer-contracts (buyer principal) (contract-id uint))
  (let
    (
      (current-contracts (default-to (list) (map-get? buyer-contracts buyer)))
    )
    (map-set buyer-contracts buyer (unwrap! (as-max-len? (append current-contracts contract-id) u100) false))
  )
)

(define-private (update-crop-market-data (crop-type uint) (quantity uint) (price uint) (is-new bool))
  (let
    (
      (current-data (default-to 
        { total-contracts: u0, total-quantity: u0, average-price: u0, active-contracts: u0 }
        (map-get? crop-market-data crop-type)
      ))
      (new-total-contracts (if is-new (+ (get total-contracts current-data) u1) (get total-contracts current-data)))
      (new-total-quantity (+ (get total-quantity current-data) quantity))
      (new-active-contracts (if is-new (+ (get active-contracts current-data) u1) (get active-contracts current-data)))
      (total-value (+ (* (get total-quantity current-data) (get average-price current-data)) (* quantity price)))
      (new-average (if (> new-total-quantity u0) (/ total-value new-total-quantity) u0))
    )
    (map-set crop-market-data crop-type {
      total-contracts: new-total-contracts,
      total-quantity: new-total-quantity,
      average-price: new-average,
      active-contracts: new-active-contracts
    })
  )
)

(define-private (decrease-active-contracts (crop-type uint))
  (let
    (
      (current-data (unwrap! (map-get? crop-market-data crop-type) false))
      (new-active (if (> (get active-contracts current-data) u0) 
                      (- (get active-contracts current-data) u1) 
                      u0))
    )
    (map-set crop-market-data crop-type (merge current-data { active-contracts: new-active }))
  )
)

;; Public Functions

;; Create a new futures contract
(define-public (create-futures-contract 
  (crop-type uint)
  (quantity uint)
  (strike-price uint)
  (maturity-block uint)
  (collateral-amount uint))
  (let
    (
      (contract-id (+ (var-get contract-counter) u1))
      (required-collateral (calculate-collateral quantity strike-price))
      (total-value (* quantity strike-price))
    )
    ;; Validations
    (asserts! (is-valid-crop-type crop-type) err-invalid-crop-type)
    (asserts! (> quantity u0) err-invalid-amount)
    (asserts! (> strike-price u0) err-invalid-amount)
    (asserts! (> maturity-block stacks-block-height) err-invalid-maturity)
    (asserts! (>= collateral-amount required-collateral) err-insufficient-collateral)
    
    ;; Transfer collateral from farmer
    (try! (stx-transfer? collateral-amount tx-sender (as-contract tx-sender)))
    
    ;; Create contract
    (map-set futures-contracts contract-id {
      farmer: tx-sender,
      buyer: none,
      crop-type: crop-type,
      quantity: quantity,
      strike-price: strike-price,
      maturity-block: maturity-block,
      collateral-amount: collateral-amount,
      buyer-payment: u0,
      is-settled: false,
      is-active: true,
      settlement-price: u0,
      created-at: stacks-block-height
    })
    
    ;; Update farmer contracts list
    (add-to-farmer-contracts tx-sender contract-id)
    
    ;; Update market data
    (update-crop-market-data crop-type quantity strike-price true)
    
    ;; Update counter
    (var-set contract-counter contract-id)
    
    (ok contract-id)
  )
)

;; Purchase a futures contract
(define-public (purchase-contract (contract-id uint))
  (let
    (
      (contract (unwrap! (map-get? futures-contracts contract-id) err-not-found))
      (payment-amount (* (get quantity contract) (get strike-price contract)))
      (platform-fee (calculate-platform-fee payment-amount))
      (farmer-payment (- payment-amount platform-fee))
    )
    ;; Validations
    (asserts! (get is-active contract) err-not-found)
    (asserts! (is-none (get buyer contract)) err-already-purchased)
    (asserts! (not (is-eq tx-sender (get farmer contract))) err-unauthorized)
    
    ;; Transfer payment from buyer to contract and farmer
    (try! (stx-transfer? farmer-payment tx-sender (get farmer contract)))
    (try! (stx-transfer? platform-fee tx-sender (as-contract tx-sender)))
    
    ;; Update contract with buyer
    (map-set futures-contracts contract-id (merge contract {
      buyer: (some tx-sender),
      buyer-payment: payment-amount
    }))
    
    ;; Add to buyer contracts
    (add-to-buyer-contracts tx-sender contract-id)
    
    ;; Update volume
    (var-set total-volume (+ (var-get total-volume) payment-amount))
    
    (ok true)
  )
)

;; Settle a mature contract
(define-public (settle-contract (contract-id uint) (final-settlement-price uint))
  (let
    (
      (contract (unwrap! (map-get? futures-contracts contract-id) err-not-found))
      (is-farmer (is-eq tx-sender (get farmer contract)))
      (is-buyer (is-eq (some tx-sender) (get buyer contract)))
      (collateral (get collateral-amount contract))
    )
    ;; Validations
    (asserts! (or is-farmer is-buyer) err-unauthorized)
    (asserts! (get is-active contract) err-not-found)
    (asserts! (>= stacks-block-height (get maturity-block contract)) err-contract-not-mature)
    (asserts! (not (get is-settled contract)) err-already-settled)
    (asserts! (is-some (get buyer contract)) err-not-found)
    
    ;; Return collateral to farmer
    (try! (as-contract (stx-transfer? collateral tx-sender (get farmer contract))))
    
    ;; Update contract as settled
    (map-set futures-contracts contract-id (merge contract {
      is-settled: true,
      is-active: false,
      settlement-price: final-settlement-price
    }))
    
    ;; Record settlement
    (map-set contract-settlements contract-id {
      settled-by: tx-sender,
      settlement-block: stacks-block-height,
      farmer-payout: (get buyer-payment contract),
      buyer-payout: u0
    })
    
    ;; Update statistics
    (decrease-active-contracts (get crop-type contract))
    (var-set total-settled-contracts (+ (var-get total-settled-contracts) u1))
    
    (ok true)
  )
)

;; Cancel an unpurchased contract
(define-public (cancel-contract (contract-id uint))
  (let
    (
      (contract (unwrap! (map-get? futures-contracts contract-id) err-not-found))
      (collateral (get collateral-amount contract))
    )
    ;; Validations
    (asserts! (is-eq tx-sender (get farmer contract)) err-unauthorized)
    (asserts! (get is-active contract) err-not-found)
    (asserts! (is-none (get buyer contract)) err-cannot-cancel)
    (asserts! (not (get is-settled contract)) err-already-settled)
    
    ;; Return collateral to farmer
    (try! (as-contract (stx-transfer? collateral tx-sender (get farmer contract))))
    
    ;; Deactivate contract
    (map-set futures-contracts contract-id (merge contract {
      is-active: false
    }))
    
    ;; Update market data
    (decrease-active-contracts (get crop-type contract))
    
    (ok true)
  )
)

;; Administrative function to update platform fee
(define-public (set-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-fee u10) err-invalid-amount)
    (var-set platform-fee-percent new-fee)
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-contract (contract-id uint))
  (map-get? futures-contracts contract-id)
)

(define-read-only (get-farmer-contracts (farmer principal))
  (default-to (list) (map-get? farmer-contracts farmer))
)

(define-read-only (get-buyer-contracts (buyer principal))
  (default-to (list) (map-get? buyer-contracts buyer))
)

(define-read-only (get-crop-market-data (crop-type uint))
  (map-get? crop-market-data crop-type)
)

(define-read-only (get-contract-counter)
  (var-get contract-counter)
)

(define-read-only (get-platform-fee)
  (var-get platform-fee-percent)
)

(define-read-only (get-total-volume)
  (var-get total-volume)
)

(define-read-only (get-total-settled-contracts)
  (var-get total-settled-contracts)
)

(define-read-only (get-settlement-info (contract-id uint))
  (map-get? contract-settlements contract-id)
)

(define-read-only (is-contract-mature (contract-id uint))
  (match (map-get? futures-contracts contract-id)
    contract (ok (>= stacks-block-height (get maturity-block contract)))
    err-not-found
  )
)

(define-read-only (get-required-collateral (quantity uint) (strike-price uint))
  (ok (calculate-collateral quantity strike-price))
)

(define-read-only (calculate-contract-value (contract-id uint))
  (match (map-get? futures-contracts contract-id)
    contract (ok (* (get quantity contract) (get strike-price contract)))
    err-not-found
  )
)

(define-read-only (get-active-contracts-by-crop (crop-type uint))
  (match (map-get? crop-market-data crop-type)
    data (ok (get active-contracts data))
    (ok u0)
  )
)

(define-read-only (get-contract-status (contract-id uint))
  (match (map-get? futures-contracts contract-id)
    contract (ok {
      is-active: (get is-active contract),
      is-settled: (get is-settled contract),
      has-buyer: (is-some (get buyer contract)),
      is-mature: (>= stacks-block-height (get maturity-block contract))
    })
    err-not-found
  )
)

(define-read-only (get-contract-owner)
  (ok contract-owner)
)

;; title: futures-market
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

