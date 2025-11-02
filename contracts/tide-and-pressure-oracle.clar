;; Tide and Pressure Oracle Contract
;; Manages tide gauge and atmospheric pressure data for coastal monitoring

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-invalid-station (err u101))
(define-constant err-invalid-data (err u102))
(define-constant err-station-exists (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-no-data (err u105))

;; Data Variables
(define-data-var station-count uint u0)
(define-data-var data-entry-count uint u0)

;; Data Maps
(define-map stations
  { station-id: uint }
  {
    name: (string-ascii 50),
    latitude: int,
    longitude: int,
    elevation: int,
    active: bool,
    created-at: uint
  }
)

(define-map station-operators
  { station-id: uint, operator: principal }
  { authorized: bool }
)

(define-map tide-readings
  { station-id: uint, timestamp: uint }
  {
    water-level: int,
    measurement-quality: uint,
    datum-offset: int,
    entry-id: uint
  }
)

(define-map pressure-readings
  { station-id: uint, timestamp: uint }
  {
    pressure: uint,
    temperature: int,
    measurement-quality: uint,
    entry-id: uint
  }
)

(define-map latest-reading
  { station-id: uint }
  {
    last-tide-timestamp: uint,
    last-pressure-timestamp: uint,
    last-water-level: int,
    last-pressure: uint
  }
)

;; Authorization Functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-station-operator (station-id uint))
  (default-to false
    (get authorized (map-get? station-operators { station-id: station-id, operator: tx-sender }))
  )
)

;; Station Management Functions
(define-public (register-station (name (string-ascii 50)) (latitude int) (longitude int) (elevation int))
  (let
    (
      (new-station-id (+ (var-get station-count) u1))
    )
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (and (>= latitude (* -90 1000000)) (<= latitude (* 90 1000000))) err-invalid-data)
    (asserts! (and (>= longitude (* -180 1000000)) (<= longitude (* 180 1000000))) err-invalid-data)
    
    (map-set stations
      { station-id: new-station-id }
      {
        name: name,
        latitude: latitude,
        longitude: longitude,
        elevation: elevation,
        active: true,
        created-at: stacks-block-height
      }
    )
    
    (var-set station-count new-station-id)
    (ok new-station-id)
  )
)

(define-public (authorize-operator (station-id uint) (operator principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (is-some (map-get? stations { station-id: station-id })) err-invalid-station)
    
    (map-set station-operators
      { station-id: station-id, operator: operator }
      { authorized: true }
    )
    (ok true)
  )
)

(define-public (deactivate-station (station-id uint))
  (let
    (
      (station (unwrap! (map-get? stations { station-id: station-id }) err-invalid-station))
    )
    (asserts! (is-contract-owner) err-owner-only)
    
    (map-set stations
      { station-id: station-id }
      (merge station { active: false })
    )
    (ok true)
  )
)

;; Data Submission Functions
(define-public (submit-tide-reading (station-id uint) (timestamp uint) (water-level int) (quality uint) (datum-offset int))
  (let
    (
      (station (unwrap! (map-get? stations { station-id: station-id }) err-invalid-station))
      (entry-id (+ (var-get data-entry-count) u1))
    )
    (asserts! (or (is-contract-owner) (is-station-operator station-id)) err-unauthorized)
    (asserts! (get active station) err-invalid-station)
    (asserts! (<= quality u100) err-invalid-data)
    
    (map-set tide-readings
      { station-id: station-id, timestamp: timestamp }
      {
        water-level: water-level,
        measurement-quality: quality,
        datum-offset: datum-offset,
        entry-id: entry-id
      }
    )
    
    (map-set latest-reading
      { station-id: station-id }
      {
        last-tide-timestamp: timestamp,
        last-pressure-timestamp: (default-to u0 (get last-pressure-timestamp (map-get? latest-reading { station-id: station-id }))),
        last-water-level: water-level,
        last-pressure: (default-to u0 (get last-pressure (map-get? latest-reading { station-id: station-id })))
      }
    )
    
    (var-set data-entry-count entry-id)
    (ok entry-id)
  )
)

(define-public (submit-pressure-reading (station-id uint) (timestamp uint) (pressure uint) (temperature int) (quality uint))
  (let
    (
      (station (unwrap! (map-get? stations { station-id: station-id }) err-invalid-station))
      (entry-id (+ (var-get data-entry-count) u1))
    )
    (asserts! (or (is-contract-owner) (is-station-operator station-id)) err-unauthorized)
    (asserts! (get active station) err-invalid-station)
    (asserts! (<= quality u100) err-invalid-data)
    (asserts! (and (>= pressure u90000) (<= pressure u110000)) err-invalid-data)
    
    (map-set pressure-readings
      { station-id: station-id, timestamp: timestamp }
      {
        pressure: pressure,
        temperature: temperature,
        measurement-quality: quality,
        entry-id: entry-id
      }
    )
    
    (map-set latest-reading
      { station-id: station-id }
      {
        last-tide-timestamp: (default-to u0 (get last-tide-timestamp (map-get? latest-reading { station-id: station-id }))),
        last-pressure-timestamp: timestamp,
        last-water-level: (default-to 0 (get last-water-level (map-get? latest-reading { station-id: station-id }))),
        last-pressure: pressure
      }
    )
    
    (var-set data-entry-count entry-id)
    (ok entry-id)
  )
)

;; Read-Only Functions
(define-read-only (get-station (station-id uint))
  (map-get? stations { station-id: station-id })
)

(define-read-only (get-tide-reading (station-id uint) (timestamp uint))
  (map-get? tide-readings { station-id: station-id, timestamp: timestamp })
)

(define-read-only (get-pressure-reading (station-id uint) (timestamp uint))
  (map-get? pressure-readings { station-id: station-id, timestamp: timestamp })
)

(define-read-only (get-latest-reading (station-id uint))
  (map-get? latest-reading { station-id: station-id })
)

(define-read-only (get-station-count)
  (ok (var-get station-count))
)

(define-read-only (get-data-entry-count)
  (ok (var-get data-entry-count))
)

(define-read-only (is-operator-authorized (station-id uint) (operator principal))
  (ok (default-to false
    (get authorized (map-get? station-operators { station-id: station-id, operator: operator }))
  ))
)

;; title: tide-and-pressure-oracle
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

