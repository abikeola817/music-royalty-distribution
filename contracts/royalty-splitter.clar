;; Royalty Splitter Contract
;; Register music rights ownership, automatically distribute streaming revenues,
;; manage collaborative splits between artists, and handle performance rights payments

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-SONG-NOT-FOUND (err u101))
(define-constant ERR-INVALID-PERCENTAGE (err u102))
(define-constant ERR-INSUFFICIENT-FUNDS (err u103))
(define-constant ERR-SONG-ALREADY-EXISTS (err u104))
(define-constant ERR-INVALID-RIGHTS-HOLDER (err u105))
(define-constant ERR-PERFORMANCE-NOT-FOUND (err u106))
(define-constant ERR-INVALID-AMOUNT (err u107))
(define-constant ERR-SPLITS-TOTAL-INVALID (err u108))
(define-constant ERR-NO-RIGHTS-HOLDERS (err u109))

;; Maximum percentage (100%)
(define-constant MAX-PERCENTAGE u100)

;; Data Variables
(define-data-var song-counter uint u0)
(define-data-var performance-counter uint u0)
(define-data-var total-revenue-distributed uint u0)

;; Data Maps
(define-map songs
  uint
  {
    title: (string-utf8 100),
    album: (string-utf8 100),
    creator: principal,
    total-revenue: uint,
    total-performances: uint,
    created-at: uint,
    rights-holders-count: uint
  }
)

(define-map song-rights
  { song-id: uint, holder: principal }
  {
    percentage: uint,
    total-earned: uint,
    last-payout: uint
  }
)

(define-map rights-holder-stats
  principal
  {
    total-songs: uint,
    total-earned: uint,
    total-performances: uint,
    last-activity: uint
  }
)

(define-map song-rights-holders
  uint
  (list 5 principal)
)

(define-map performances
  uint
  {
    song-id: uint,
    venue: (string-utf8 100),
    performance-fee: uint,
    performer: principal,
    timestamp: uint,
    distributed: bool
  }
)

(define-map revenue-history
  uint
  {
    song-id: uint,
    amount: uint,
    timestamp: uint,
    source: (string-utf8 50)
  }
)

(define-map payout-history
  { recipient: principal, payout-id: uint }
  {
    song-id: uint,
    amount: uint,
    timestamp: uint,
    source: (string-utf8 50)
  }
)

(define-data-var payout-counter uint u0)

;; Private Functions
(define-private (is-song-rights-holder (song-id uint) (holder principal))
  (is-some (map-get? song-rights { song-id: song-id, holder: holder }))
)

(define-private (validate-splits-total (splits (list 5 { holder: principal, percentage: uint })))
  (let (
    (total-percentage (fold + (map get-percentage splits) u0))
  )
    (is-eq total-percentage MAX-PERCENTAGE)
  )
)

(define-private (get-percentage (split { holder: principal, percentage: uint }))
  (get percentage split)
)

(define-private (distribute-to-holder
    (split { holder: principal, percentage: uint })
    (acc { song-id: uint, total-amount: uint, source: (string-utf8 50), distributed: uint })
  )
  (let (
    (holder (get holder split))
    (percentage (get percentage split))
    (amount (/ (* (get total-amount acc) percentage) MAX-PERCENTAGE))
    (payout-id (+ (var-get payout-counter) u1))
  )
    ;; Transfer STX to rights holder
    (unwrap-panic (stx-transfer? amount tx-sender holder))
    
    ;; Update rights holder stats
    (let (
      (current-rights (default-to
        { percentage: u0, total-earned: u0, last-payout: u0 }
        (map-get? song-rights { song-id: (get song-id acc), holder: holder })
      ))
      (current-stats (default-to
        { total-songs: u0, total-earned: u0, total-performances: u0, last-activity: u0 }
        (map-get? rights-holder-stats holder)
      ))
    )
      ;; Update song-specific rights
      (map-set song-rights
        { song-id: (get song-id acc), holder: holder }
        {
          percentage: percentage,
          total-earned: (+ (get total-earned current-rights) amount),
          last-payout: block-height
        }
      )
      
      ;; Update holder overall stats
      (map-set rights-holder-stats
        holder
        {
          total-songs: (get total-songs current-stats),
          total-earned: (+ (get total-earned current-stats) amount),
          total-performances: (get total-performances current-stats),
          last-activity: block-height
        }
      )
      
      ;; Record payout history
      (map-set payout-history
        { recipient: holder, payout-id: payout-id }
        {
          song-id: (get song-id acc),
          amount: amount,
          timestamp: block-height,
          source: (get source acc)
        }
      )
      
      (var-set payout-counter payout-id)
    )
    
    ;; Return updated accumulator
    {
      song-id: (get song-id acc),
      total-amount: (get total-amount acc),
      source: (get source acc),
      distributed: (+ (get distributed acc) amount)
    }
  )
)

(define-private (add-rights-holder-to-song
    (split { holder: principal, percentage: uint })
    (acc { song-id: uint, holders: (list 5 principal) })
  )
  {
    song-id: (get song-id acc),
    holders: (unwrap-panic (as-max-len? (append (get holders acc) (get holder split)) u5))
  }
)

;; Public Functions
(define-public (register-song
    (title (string-utf8 100))
    (album (string-utf8 100))
    (rights-splits (list 5 { holder: principal, percentage: uint }))
  )
  (let (
    (song-id (+ (var-get song-counter) u1))
    (rights-count (len rights-splits))
  )
    (asserts! (> rights-count u0) ERR-NO-RIGHTS-HOLDERS)
    (asserts! (validate-splits-total rights-splits) ERR-SPLITS-TOTAL-INVALID)
    
    ;; Create song record
    (map-set songs song-id
      {
        title: title,
        album: album,
        creator: tx-sender,
        total-revenue: u0,
        total-performances: u0,
        created-at: block-height,
        rights-holders-count: rights-count
      }
    )
    
    ;; Set rights for each holder
    (fold add-rights-holder rights-splits song-id)
    
    ;; Store rights holders list
    (let (
      (holders-result (fold add-rights-holder-to-song
        rights-splits
        { song-id: song-id, holders: (list) }
      ))
    )
      (map-set song-rights-holders song-id (get holders holders-result))
    )
    
    ;; Update counter
    (var-set song-counter song-id)
    
    (ok song-id)
  )
)

(define-private (add-rights-holder
    (split { holder: principal, percentage: uint })
    (song-id uint)
  )
  (let (
    (holder (get holder split))
    (percentage (get percentage split))
  )
    ;; Set song-specific rights
    (map-set song-rights
      { song-id: song-id, holder: holder }
      {
        percentage: percentage,
        total-earned: u0,
        last-payout: u0
      }
    )
    
    ;; Update holder's overall stats
    (let (
      (current-stats (default-to
        { total-songs: u0, total-earned: u0, total-performances: u0, last-activity: u0 }
        (map-get? rights-holder-stats holder)
      ))
    )
      (map-set rights-holder-stats
        holder
        {
          total-songs: (+ (get total-songs current-stats) u1),
          total-earned: (get total-earned current-stats),
          total-performances: (get total-performances current-stats),
          last-activity: block-height
        }
      )
    )
    song-id
  )
)

(define-public (distribute-royalties
    (song-id uint)
    (amount uint)
    (source (string-utf8 50))
  )
  (let (
    (song (unwrap! (map-get? songs song-id) ERR-SONG-NOT-FOUND))
    (rights-holders (unwrap! (map-get? song-rights-holders song-id) ERR-SONG-NOT-FOUND))
  )
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    
    ;; Distribute to each rights holder
    (let (
      (distribution-result (fold distribute-to-holder-by-principal
        rights-holders
        {
          song-id: song-id,
          total-amount: amount,
          source: source,
          distributed: u0
        }
      ))
    )
      ;; Update song total revenue
      (map-set songs song-id
        (merge song
          {
            total-revenue: (+ (get total-revenue song) amount)
          }
        )
      )
      
      ;; Update global counter
      (var-set total-revenue-distributed (+ (var-get total-revenue-distributed) amount))
      
      ;; Record revenue history
      (map-set revenue-history
        (+ (var-get song-counter) (var-get performance-counter))
        {
          song-id: song-id,
          amount: amount,
          timestamp: block-height,
          source: source
        }
      )
      
      (ok (get distributed distribution-result))
    )
  )
)

(define-private (distribute-to-holder-by-principal
    (holder principal)
    (acc { song-id: uint, total-amount: uint, source: (string-utf8 50), distributed: uint })
  )
  (let (
    (rights (unwrap-panic (map-get? song-rights { song-id: (get song-id acc), holder: holder })))
    (percentage (get percentage rights))
    (amount (/ (* (get total-amount acc) percentage) MAX-PERCENTAGE))
    (payout-id (+ (var-get payout-counter) u1))
  )
    ;; Transfer STX to rights holder
    (unwrap-panic (stx-transfer? amount tx-sender holder))
    
    ;; Update rights holder stats
    (map-set song-rights
      { song-id: (get song-id acc), holder: holder }
      {
        percentage: percentage,
        total-earned: (+ (get total-earned rights) amount),
        last-payout: block-height
      }
    )
    
    ;; Update holder overall stats
    (let (
      (current-stats (default-to
        { total-songs: u0, total-earned: u0, total-performances: u0, last-activity: u0 }
        (map-get? rights-holder-stats holder)
      ))
    )
      (map-set rights-holder-stats
        holder
        {
          total-songs: (get total-songs current-stats),
          total-earned: (+ (get total-earned current-stats) amount),
          total-performances: (get total-performances current-stats),
          last-activity: block-height
        }
      )
    )
    
    ;; Record payout history
    (map-set payout-history
      { recipient: holder, payout-id: payout-id }
      {
        song-id: (get song-id acc),
        amount: amount,
        timestamp: block-height,
        source: (get source acc)
      }
    )
    
    (var-set payout-counter payout-id)
    
    ;; Return updated accumulator
    {
      song-id: (get song-id acc),
      total-amount: (get total-amount acc),
      source: (get source acc),
      distributed: (+ (get distributed acc) amount)
    }
  )
)

(define-public (claim-performance
    (song-id uint)
    (venue (string-utf8 100))
    (performance-fee uint)
  )
  (let (
    (song (unwrap! (map-get? songs song-id) ERR-SONG-NOT-FOUND))
    (performance-id (+ (var-get performance-counter) u1))
  )
    (asserts! (> performance-fee u0) ERR-INVALID-AMOUNT)
    (asserts! (is-song-rights-holder song-id tx-sender) ERR-NOT-AUTHORIZED)
    
    ;; Record performance
    (map-set performances performance-id
      {
        song-id: song-id,
        venue: venue,
        performance-fee: performance-fee,
        performer: tx-sender,
        timestamp: block-height,
        distributed: false
      }
    )
    
    ;; Update song performance count
    (map-set songs song-id
      (merge song
        {
          total-performances: (+ (get total-performances song) u1)
        }
      )
    )
    
    ;; Update performer stats
    (let (
      (current-stats (default-to
        { total-songs: u0, total-earned: u0, total-performances: u0, last-activity: u0 }
        (map-get? rights-holder-stats tx-sender)
      ))
    )
      (map-set rights-holder-stats
        tx-sender
        {
          total-songs: (get total-songs current-stats),
          total-earned: (get total-earned current-stats),
          total-performances: (+ (get total-performances current-stats) u1),
          last-activity: block-height
        }
      )
    )
    
    ;; Update counter
    (var-set performance-counter performance-id)
    
    ;; Automatically distribute performance fee
    (try! (distribute-royalties song-id performance-fee u"performance"))
    
    ;; Mark as distributed
    (map-set performances performance-id
      (merge (unwrap-panic (map-get? performances performance-id))
        { distributed: true }
      )
    )
    
    (ok performance-id)
  )
)

(define-public (update-splits
    (song-id uint)
    (new-splits (list 5 { holder: principal, percentage: uint }))
  )
  (let (
    (song (unwrap! (map-get? songs song-id) ERR-SONG-NOT-FOUND))
    (rights-count (len new-splits))
  )
    (asserts! (is-eq tx-sender (get creator song)) ERR-NOT-AUTHORIZED)
    (asserts! (> rights-count u0) ERR-NO-RIGHTS-HOLDERS)
    (asserts! (validate-splits-total new-splits) ERR-SPLITS-TOTAL-INVALID)
    
    ;; Update rights for each holder
    (fold update-rights-holder new-splits song-id)
    
    ;; Update rights holders list
    (let (
      (holders-result (fold add-rights-holder-to-song
        new-splits
        { song-id: song-id, holders: (list) }
      ))
    )
      (map-set song-rights-holders song-id (get holders holders-result))
    )
    
    ;; Update song rights holders count
    (map-set songs song-id
      (merge song
        { rights-holders-count: rights-count }
      )
    )
    
    (ok song-id)
  )
)

(define-private (update-rights-holder
    (split { holder: principal, percentage: uint })
    (song-id uint)
  )
  (let (
    (holder (get holder split))
    (percentage (get percentage split))
    (current-rights (default-to
      { percentage: u0, total-earned: u0, last-payout: u0 }
      (map-get? song-rights { song-id: song-id, holder: holder })
    ))
  )
    (map-set song-rights
      { song-id: song-id, holder: holder }
      {
        percentage: percentage,
        total-earned: (get total-earned current-rights),
        last-payout: (get last-payout current-rights)
      }
    )
    song-id
  )
)

;; Read-only functions
(define-read-only (get-song-details (song-id uint))
  (map-get? songs song-id)
)

(define-read-only (get-song-rights (song-id uint) (holder principal))
  (map-get? song-rights { song-id: song-id, holder: holder })
)

(define-read-only (get-rights-holder-info (holder principal))
  (map-get? rights-holder-stats holder)
)

(define-read-only (get-song-rights-holders (song-id uint))
  (map-get? song-rights-holders song-id)
)

(define-read-only (get-performance-details (performance-id uint))
  (map-get? performances performance-id)
)

(define-read-only (get-payout-history (recipient principal) (payout-id uint))
  (map-get? payout-history { recipient: recipient, payout-id: payout-id })
)

(define-read-only (calculate-split (song-id uint) (amount uint))
  (let (
    (song (map-get? songs song-id))
  )
    (if (is-some song)
      (some {
        song-id: song-id,
        total-amount: amount,
        estimated-splits: "Use get-song-rights-holders to see current splits"
      })
      none
    )
  )
)

(define-read-only (get-contract-stats)
  {
    total-songs: (var-get song-counter),
    total-performances: (var-get performance-counter),
    total-revenue-distributed: (var-get total-revenue-distributed),
    total-payouts: (var-get payout-counter)
  }
)
