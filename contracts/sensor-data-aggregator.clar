;;; Sensor Data Aggregator Contract
;;; Collects and processes data streams from IoT sensors for predictive maintenance

;; Define error codes
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INVALID_SENSOR (err u101))
(define-constant ERR_INVALID_DATA (err u102))
(define-constant ERR_THRESHOLD_EXISTS (err u103))
(define-constant ERR_THRESHOLD_NOT_FOUND (err u104))
(define-constant ERR_ANOMALY_REPORT_EXISTS (err u105))

;; Define data structures
;; Sensor types: 1=Temperature, 2=Vibration, 3=Pressure, 4=Acoustic
(define-map sensors 
  { sensor-id: uint }
  {
    sensor-type: uint,
    manufacturer: (string-ascii 64),
    equipment-id: uint,
    installation-date: uint,
    last-maintenance-date: uint,
    is-active: bool
  }
)

;; Data normalization factors for different sensor types and manufacturers
(define-map normalization-factors
  { sensor-type: uint, manufacturer: (string-ascii 64) }
  { calibration-factor: int, offset: int }
)

;; Store sensor readings with timestamps
(define-map sensor-readings
  { sensor-id: uint, timestamp: uint }
  { 
    raw-value: int, 
    normalized-value: int,
    status: (string-ascii 20) ;; "normal", "warning", "critical"
  }
)

;; Anomaly detection thresholds per sensor type
(define-map anomaly-thresholds
  { sensor-type: uint, threshold-id: uint }
  {
    warning-threshold: int,
    critical-threshold: int,
    direction: (string-ascii 5), ;; "above" or "below"
    created-at: uint
  }
)

;; Anomaly reports
(define-map anomaly-reports
  { report-id: uint }
  {
    sensor-id: uint,
    timestamp: uint,
    severity: (string-ascii 10),
    description: (string-ascii 200),
    normalized-value: int,
    threshold-value: int,
    acknowledged: bool
  }
)

;; Track the next available IDs
(define-data-var next-report-id uint u1)
(define-data-var next-threshold-id uint u1)

;; Access control - only contract owner can perform admin functions
(define-constant CONTRACT_OWNER tx-sender)
(define-read-only (is-contract-owner (caller principal))
  (is-eq caller CONTRACT_OWNER)
)

;; Authorized sensor operators
(define-map authorized-operators
  { operator: principal }
  { is-authorized: bool }
)

;; Function to authorize an operator
(define-public (authorize-operator (operator principal))
  (begin
    (asserts! (is-contract-owner tx-sender) ERR_UNAUTHORIZED)
    (ok (map-set authorized-operators { operator: operator } { is-authorized: true }))
  )
)

;; Function to revoke operator authorization
(define-public (revoke-operator (operator principal))
  (begin
    (asserts! (is-contract-owner tx-sender) ERR_UNAUTHORIZED)
    (ok (map-set authorized-operators { operator: operator } { is-authorized: false }))
  )
)

;; Check if caller is authorized
(define-read-only (is-authorized (caller principal))
  (or 
    (is-contract-owner caller)
    (default-to false (get is-authorized (map-get? authorized-operators { operator: caller })))
  )
)

;; Register a new sensor
(define-public (register-sensor
  (sensor-id uint)
  (sensor-type uint)
  (manufacturer (string-ascii 64))
  (equipment-id uint)
  (installation-date uint))
  (begin
    (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
    (ok (map-set sensors 
      { sensor-id: sensor-id }
      {
        sensor-type: sensor-type,
        manufacturer: manufacturer,
        equipment-id: equipment-id,
        installation-date: installation-date,
        last-maintenance-date: u0,
        is-active: true
      }
    ))
  )
)

;; Update sensor maintenance date
(define-public (update-maintenance-date (sensor-id uint) (maintenance-date uint))
  (let (
    (sensor-data (unwrap! (map-get? sensors { sensor-id: sensor-id }) ERR_INVALID_SENSOR))
  )
    (begin
      (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
      (ok (map-set sensors 
        { sensor-id: sensor-id }
        (merge sensor-data { last-maintenance-date: maintenance-date })
      ))
    )
  )
)

;; Set calibration factors for sensor normalization
(define-public (set-normalization-factor 
  (sensor-type uint) 
  (manufacturer (string-ascii 64)) 
  (calibration-factor int) 
  (offset int))
  (begin
    (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
    (ok (map-set normalization-factors
      { sensor-type: sensor-type, manufacturer: manufacturer }
      { calibration-factor: calibration-factor, offset: offset }
    ))
  )
)

;; Record a sensor reading and perform anomaly detection
(define-public (record-sensor-reading 
  (sensor-id uint) 
  (raw-value int))
  (let (
    (sensor-data (unwrap! (map-get? sensors { sensor-id: sensor-id }) ERR_INVALID_SENSOR))
    (normalization-data (default-to 
      { calibration-factor: 1000, offset: 0 }
      (map-get? normalization-factors 
        { 
          sensor-type: (get sensor-type sensor-data), 
          manufacturer: (get manufacturer sensor-data) 
        }
      )
    ))
    (normalized-value (+ (/ (* raw-value (get calibration-factor normalization-data)) 1000) (get offset normalization-data)))
    (current-block-time u0) ;; Simplified for compatibility
    (status (detect-anomaly (get sensor-type sensor-data) normalized-value))
  )
    (begin
      (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
      (asserts! (get is-active sensor-data) ERR_INVALID_SENSOR)
      
      ;; Record the sensor reading
      (map-set sensor-readings
        { sensor-id: sensor-id, timestamp: current-block-time }
        { raw-value: raw-value, normalized-value: normalized-value, status: status }
      )
      
      ;; If status is not normal, create an anomaly report
      (if (not (is-eq status "normal"))
        (try! (create-anomaly-report sensor-id current-block-time normalized-value status))
        true
      )
      
      (ok { 
        sensor-id: sensor-id, 
        timestamp: current-block-time, 
        raw-value: raw-value, 
        normalized-value: normalized-value,
        status: status
      })
    )
  )
)

;; Detect anomalies based on thresholds
(define-read-only (detect-anomaly (sensor-type uint) (value int))
  (let (
    (threshold (map-get? anomaly-thresholds { sensor-type: sensor-type, threshold-id: u0 }))
  )
    (if (is-some threshold)
      (let (
        (threshold-data (unwrap-panic threshold))
        (warning-threshold (get warning-threshold threshold-data))
        (critical-threshold (get critical-threshold threshold-data))
        (direction (get direction threshold-data))
      )
        (if (check-threshold critical-threshold direction value) 
          "critical"
          (if (check-threshold warning-threshold direction value)
            "warning"
            "normal"
          )
        )
      )
      "normal"
    )
  )
)

;; Helper function to check a value against all thresholds
(define-read-only (check-thresholds 
  (threshold { threshold-id: uint, warning-threshold: int, critical-threshold: int, direction: (string-ascii 5) }) 
  (current-status (string-ascii 20))
  (value int))
  (let (
    (value-exceeds-critical (check-threshold 
      (get critical-threshold threshold) 
      (get direction threshold) 
      value))
    (value-exceeds-warning (check-threshold 
      (get warning-threshold threshold) 
      (get direction threshold) 
      value))
  )
    (if (and value-exceeds-critical (is-eq current-status "normal")) 
      "critical"
      (if (and value-exceeds-warning (is-eq current-status "normal"))
        "warning"
        current-status
      )
    )
  )
)

;; Check if a value exceeds a threshold based on direction
(define-read-only (check-threshold (threshold int) (direction (string-ascii 5)) (value int))
  (if (is-eq direction "above")
    (> value threshold)
    (< value threshold)
  )
)

;; Add a new anomaly threshold
(define-public (add-anomaly-threshold
  (sensor-type uint)
  (warning-threshold int)
  (critical-threshold int)
  (direction (string-ascii 5)))
  (let (
    (threshold-id (var-get next-threshold-id))
    (current-block-time u0) ;; Simplified for compatibility
  )
    (begin
      (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
      (asserts! (or (is-eq direction "above") (is-eq direction "below")) ERR_INVALID_DATA)
      
      (var-set next-threshold-id (+ threshold-id u1))
      
      (ok (map-set anomaly-thresholds
        { sensor-type: sensor-type, threshold-id: threshold-id }
        {
          warning-threshold: warning-threshold,
          critical-threshold: critical-threshold,
          direction: direction,
          created-at: current-block-time
        }
      ))
    )
  )
)

;; Create an anomaly report
(define-public (create-anomaly-report (sensor-id uint) (timestamp uint) (value int) (severity (string-ascii 10)))
  (let (
    (report-id (var-get next-report-id))
    (sensor-type-unwrapped (default-to u0 (get-sensor-type sensor-id)))
    (threshold-value (get-threshold-for-status sensor-type-unwrapped severity))
  )
    (begin
      (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
      
      (var-set next-report-id (+ report-id u1))
      
      (ok (map-set anomaly-reports
        { report-id: report-id }
        {
          sensor-id: sensor-id,
          timestamp: timestamp,
          severity: severity,
          description: (generate-anomaly-description sensor-id severity),
          normalized-value: value,
          threshold-value: threshold-value,
          acknowledged: false
        }
      ))
    )
  )
)

;; Get a sensor's type
(define-read-only (get-sensor-type (sensor-id uint))
  (get sensor-type (map-get? sensors { sensor-id: sensor-id }))
)

;; Get all thresholds for a sensor type
(define-read-only (get-thresholds-by-sensor-type (sensor-type uint))
  (filter get-threshold-by-sensor-type (map get-threshold-tuples (get-threshold-ids)))
)

;; Helper function to get all threshold IDs
(define-read-only (get-threshold-ids)
  (list u0 u1 u2 u3 u4 u5 u6 u7 u8 u9)
)

;; Helper function to convert threshold ID to tuple
(define-read-only (get-threshold-tuples (threshold-id uint))
  { sensor-type: u0, threshold-id: threshold-id }
)

;; Helper function to filter thresholds by sensor type
(define-read-only (get-threshold-by-sensor-type (key { sensor-type: uint, threshold-id: uint }))
  (let (
    (threshold-data (map-get? anomaly-thresholds key))
  )
    (and 
      (is-some threshold-data)
      (is-eq (get sensor-type key) (get sensor-type key))
    )
  )
)

;; Get threshold by ID 
(define-read-only (get-threshold 
  (sensor-type uint)
  (threshold-id uint)) 
  (map-get? anomaly-thresholds { sensor-type: sensor-type, threshold-id: threshold-id })
)

;; Get threshold value for a specific status
(define-read-only (get-threshold-for-status (sensor-type uint) (status (string-ascii 20)))
  (let (
    (threshold (map-get? anomaly-thresholds { sensor-type: sensor-type, threshold-id: u0 }))
  )
    (if (is-some threshold)
      (let (
        (threshold-data (unwrap-panic threshold))
      )
        (if (is-eq status "warning")
          (get warning-threshold threshold-data)
          (get critical-threshold threshold-data)
        )
      )
      0 ;; Default value if no threshold exists
    )
  )
)

;; Generate a description for an anomaly
(define-read-only (generate-anomaly-description (sensor-id uint) (severity (string-ascii 20)))
  (let (
    (sensor-data (default-to 
      { sensor-type: u0, manufacturer: "unknown", equipment-id: u0 }
      (map-get? sensors { sensor-id: sensor-id })
    ))
    (sensor-type-name (get-sensor-type-name (get sensor-type sensor-data)))
  )
    (concat 
      (concat severity " ")
      (concat 
        (concat sensor-type-name " ")
        (concat 
          (concat "anomaly detected on equipment ID " (unwrap-panic (element-at (list "0" "1" "2" "3" "4" "5") (get equipment-id sensor-data))))
          (concat " (" (get manufacturer sensor-data))
        )
      )
    )
  )
)

;; Get sensor type name
(define-read-only (get-sensor-type-name (sensor-type uint))
  (if (is-eq sensor-type u1)
    "temperature"
    (if (is-eq sensor-type u2)
      "vibration"
      (if (is-eq sensor-type u3)
        "pressure"
        (if (is-eq sensor-type u4)
          "acoustic"
          "unknown"
        )
      )
    )
  )
)

;; Get historical sensor readings for a specific sensor
(define-read-only (get-sensor-readings (sensor-id uint) (start-time uint) (end-time uint))
  (list) ;; Simplified implementation - would return actual readings in full implementation
)

;; Helper function for get-sensor-readings
(define-read-only (filter-by-time-range (reading { timestamp: uint }))
  true ;; Simplified for brevity - would normally filter by time range
)

;; Get all unacknowledged anomaly reports
(define-read-only (get-unacknowledged-anomalies)
  (filter is-unacknowledged (map get-report-tuples (get-report-ids)))
)

;; Helper function to get all report IDs
(define-read-only (get-report-ids)
  (list u1 u2 u3 u4 u5 u6 u7 u8 u9 u10)
)

;; Helper function to convert report ID to tuple
(define-read-only (get-report-tuples (report-id uint))
  { report-id: report-id }
)

;; Helper function to check if report is unacknowledged
(define-read-only (is-unacknowledged (key { report-id: uint }))
  (let (
    (report (map-get? anomaly-reports key))
  )
    (and
      (is-some report)
      (not (default-to true (get acknowledged report)))
    )
  )
)

;; Acknowledge an anomaly report
(define-public (acknowledge-anomaly (report-id uint))
  (let (
    (report (unwrap! (map-get? anomaly-reports { report-id: report-id }) ERR_INVALID_DATA))
  )
    (begin
      (asserts! (is-authorized tx-sender) ERR_UNAUTHORIZED)
      (ok (map-set anomaly-reports 
        { report-id: report-id }
        (merge report { acknowledged: true })
      ))
    )
  )
)


;; title: sensor-data-aggregator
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

