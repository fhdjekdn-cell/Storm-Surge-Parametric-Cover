;; Surge Model Oracle Contract
;; Manages hydrodynamic storm surge model predictions by coastal segments

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-invalid-segment (err u201))
(define-constant err-invalid-data (err u202))
(define-constant err-unauthorized (err u203))
(define-constant err-model-not-found (err u204))
(define-constant err-prediction-exists (err u205))

;; Data Variables
(define-data-var segment-count uint u0)
(define-data-var model-run-count uint u0)
(define-data-var prediction-count uint u0)

;; Data Maps
(define-map coastal-segments
  { segment-id: uint }
  {
    name: (string-ascii 50),
    start-latitude: int,
    start-longitude: int,
    end-latitude: int,
    end-longitude: int,
    baseline-elevation: int,
    active: bool
  }
)

(define-map authorized-models
  { model-name: (string-ascii 30) }
  {
    model-id: uint,
    operator: principal,
    resolution: uint,
    active: bool,
    registered-at: uint
  }
)

(define-map model-runs
  { model-id: uint, run-id: uint }
  {
    initialization-time: uint,
    forecast-horizon: uint,
    storm-id: (string-ascii 20),
    model-version: (string-ascii 20),
    run-timestamp: uint
  }
)

(define-map surge-predictions
  { segment-id: uint, model-id: uint, run-id: uint, forecast-time: uint }
  {
    predicted-surge: int,
    confidence-level: uint,
    wave-height: uint,
    wind-speed: uint,
    prediction-id: uint
  }
)

(define-map latest-predictions
  { segment-id: uint }
  {
    latest-model-id: uint,
    latest-run-id: uint,
    latest-forecast-time: uint,
    latest-surge: int,
    last-updated: uint
  }
)

;; Authorization Functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-authorized-model-operator (model-id uint))
  (is-eq tx-sender 
    (default-to contract-owner
      (get operator (map-get? authorized-models { model-name: (get-model-name-by-id model-id) }))
    )
  )
)

(define-private (get-model-name-by-id (model-id uint))
  (if (is-eq model-id u1) "ADCIRC"
  (if (is-eq model-id u2) "SLOSH"
  (if (is-eq model-id u3) "SELFE"
  "UNKNOWN")))
)

;; Segment Management
(define-public (register-segment (name (string-ascii 50)) (start-lat int) (start-lon int) (end-lat int) (end-lon int) (elevation int))
  (let
    (
      (new-segment-id (+ (var-get segment-count) u1))
    )
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (and (>= start-lat (* -90 1000000)) (<= start-lat (* 90 1000000))) err-invalid-data)
    (asserts! (and (>= start-lon (* -180 1000000)) (<= start-lon (* 180 1000000))) err-invalid-data)
    (asserts! (and (>= end-lat (* -90 1000000)) (<= end-lat (* 90 1000000))) err-invalid-data)
    (asserts! (and (>= end-lon (* -180 1000000)) (<= end-lon (* 180 1000000))) err-invalid-data)
    
    (map-set coastal-segments
      { segment-id: new-segment-id }
      {
        name: name,
        start-latitude: start-lat,
        start-longitude: start-lon,
        end-latitude: end-lat,
        end-longitude: end-lon,
        baseline-elevation: elevation,
        active: true
      }
    )
    
    (var-set segment-count new-segment-id)
    (ok new-segment-id)
  )
)

(define-public (register-model (model-name (string-ascii 30)) (operator principal) (resolution uint))
  (let
    (
      (new-model-id (+ u1 (var-get model-run-count)))
    )
    (asserts! (is-contract-owner) err-owner-only)
    (asserts! (is-none (map-get? authorized-models { model-name: model-name })) err-prediction-exists)
    
    (map-set authorized-models
      { model-name: model-name }
      {
        model-id: new-model-id,
        operator: operator,
        resolution: resolution,
        active: true,
        registered-at: stacks-block-height
      }
    )
    (ok new-model-id)
  )
)

;; Model Run Management
(define-public (initialize-model-run (model-id uint) (init-time uint) (horizon uint) (storm-id (string-ascii 20)) (version (string-ascii 20)))
  (let
    (
      (new-run-id (+ (var-get model-run-count) u1))
    )
    (asserts! (or (is-contract-owner) (is-authorized-model-operator model-id)) err-unauthorized)
    
    (map-set model-runs
      { model-id: model-id, run-id: new-run-id }
      {
        initialization-time: init-time,
        forecast-horizon: horizon,
        storm-id: storm-id,
        model-version: version,
        run-timestamp: stacks-block-height
      }
    )
    
    (var-set model-run-count new-run-id)
    (ok new-run-id)
  )
)

;; Prediction Submission
(define-public (submit-surge-prediction 
  (segment-id uint) 
  (model-id uint) 
  (run-id uint) 
  (forecast-time uint)
  (surge int)
  (confidence uint)
  (wave-height uint)
  (wind-speed uint)
)
  (let
    (
      (segment (unwrap! (map-get? coastal-segments { segment-id: segment-id }) err-invalid-segment))
      (model-run (unwrap! (map-get? model-runs { model-id: model-id, run-id: run-id }) err-model-not-found))
      (new-prediction-id (+ (var-get prediction-count) u1))
    )
    (asserts! (or (is-contract-owner) (is-authorized-model-operator model-id)) err-unauthorized)
    (asserts! (get active segment) err-invalid-segment)
    (asserts! (<= confidence u100) err-invalid-data)
    
    (map-set surge-predictions
      { segment-id: segment-id, model-id: model-id, run-id: run-id, forecast-time: forecast-time }
      {
        predicted-surge: surge,
        confidence-level: confidence,
        wave-height: wave-height,
        wind-speed: wind-speed,
        prediction-id: new-prediction-id
      }
    )
    
    (map-set latest-predictions
      { segment-id: segment-id }
      {
        latest-model-id: model-id,
        latest-run-id: run-id,
        latest-forecast-time: forecast-time,
        latest-surge: surge,
        last-updated: stacks-block-height
      }
    )
    
    (var-set prediction-count new-prediction-id)
    (ok new-prediction-id)
  )
)

;; Batch prediction submission
(define-public (submit-multiple-predictions
  (segment-id uint)
  (model-id uint)
  (run-id uint)
  (forecast-time-1 uint) (surge-1 int) (confidence-1 uint) (wave-1 uint) (wind-1 uint)
  (forecast-time-2 uint) (surge-2 int) (confidence-2 uint) (wave-2 uint) (wind-2 uint)
)
  (begin
    (try! (submit-surge-prediction segment-id model-id run-id forecast-time-1 surge-1 confidence-1 wave-1 wind-1))
    (submit-surge-prediction segment-id model-id run-id forecast-time-2 surge-2 confidence-2 wave-2 wind-2)
  )
)

;; Read-Only Functions
(define-read-only (get-segment (segment-id uint))
  (map-get? coastal-segments { segment-id: segment-id })
)

(define-read-only (get-model (model-name (string-ascii 30)))
  (map-get? authorized-models { model-name: model-name })
)

(define-read-only (get-model-run (model-id uint) (run-id uint))
  (map-get? model-runs { model-id: model-id, run-id: run-id })
)

(define-read-only (get-surge-prediction (segment-id uint) (model-id uint) (run-id uint) (forecast-time uint))
  (map-get? surge-predictions { segment-id: segment-id, model-id: model-id, run-id: run-id, forecast-time: forecast-time })
)

(define-read-only (get-latest-prediction (segment-id uint))
  (map-get? latest-predictions { segment-id: segment-id })
)

(define-read-only (get-segment-count)
  (ok (var-get segment-count))
)

(define-read-only (get-model-run-count)
  (ok (var-get model-run-count))
)

(define-read-only (get-prediction-count)
  (ok (var-get prediction-count))
)

;; title: surge-model-oracle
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

