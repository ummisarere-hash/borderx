;; BorderX Immigration Registry Smart Contract
;; A comprehensive system for managing legal immigration entries ethically and transparently
;; Provides secure registration, status tracking, document verification, and authority management

;; ===========================================
;; CONSTANTS
;; ===========================================

;; Error codes
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_NOT_FOUND (err u101))
(define-constant ERR_ALREADY_EXISTS (err u102))
(define-constant ERR_INVALID_STATUS (err u103))
(define-constant ERR_INVALID_DOCUMENT (err u104))
(define-constant ERR_EXPIRED (err u105))
(define-constant ERR_INVALID_PERMISSIONS (err u106))
(define-constant ERR_INVALID_PARAMETERS (err u107))

;; Immigration status constants
(define-constant STATUS_PENDING u0)
(define-constant STATUS_APPROVED u1)
(define-constant STATUS_REJECTED u2)
(define-constant STATUS_EXPIRED u3)
(define-constant STATUS_UNDER_REVIEW u4)
(define-constant STATUS_SUSPENDED u5)

;; Authority permission levels
(define-constant PERMISSION_VIEW u1)
(define-constant PERMISSION_CREATE u2)
(define-constant PERMISSION_UPDATE u4)
(define-constant PERMISSION_ADMIN u8)

;; Maximum values
(define-constant MAX_DOCUMENTS_PER_ENTRY u10)
(define-constant MAX_NAME_LENGTH u100)
(define-constant MAX_DOCUMENT_HASH_LENGTH u64)

;; ===========================================
;; DATA MAPS AND VARIABLES
;; ===========================================

;; Contract owner (deployer)
(define-data-var contract-owner principal tx-sender)

;; Next entry ID counter
(define-data-var next-entry-id uint u1)

;; Registry of immigration entries
(define-map immigration-entries
    { entry-id: uint }
    {
        applicant: principal,
        full-name: (string-ascii 100),
        nationality: (string-ascii 50),
        status: uint,
        created-at: uint,
        updated-at: uint,
        expires-at: (optional uint),
        case-officer: principal,
        notes: (string-utf8 500)
    }
)

;; Document registry for each immigration entry
(define-map entry-documents
    { entry-id: uint, document-index: uint }
    {
        document-hash: (buff 64),
        document-type: (string-ascii 50),
        uploaded-by: principal,
        uploaded-at: uint,
        verified: bool,
        verified-by: (optional principal),
        verified-at: (optional uint)
    }
)

;; Document count per entry
(define-map entry-document-count
    { entry-id: uint }
    { count: uint }
)

;; Authorized officials registry
(define-map authorities
    { official: principal }
    {
        permissions: uint,
        authorized-by: principal,
        authorized-at: uint,
        active: bool,
        department: (string-ascii 100)
    }
)

;; Status history for audit trail
(define-map status-history
    { entry-id: uint, history-index: uint }
    {
        old-status: uint,
        new-status: uint,
        changed-by: principal,
        changed-at: uint,
        reason: (string-utf8 200)
    }
)

;; Status history count per entry
(define-map entry-status-history-count
    { entry-id: uint }
    { count: uint }
)

;; Applicant to entry mapping (one-to-many)
(define-map applicant-entries
    { applicant: principal, entry-index: uint }
    { entry-id: uint }
)

;; Applicant entry count
(define-map applicant-entry-count
    { applicant: principal }
    { count: uint }
)

;; ===========================================
;; PRIVATE FUNCTIONS
;; ===========================================

;; Check if caller has required permissions
(define-private (has-permission (required-permission uint))
    (let ((authority (map-get? authorities { official: tx-sender })))
        (match authority
            auth-data (and (get active auth-data) (>= (bit-and (get permissions auth-data) required-permission) required-permission))
            false
        )
    )
)

;; Check if caller is contract owner
(define-private (is-contract-owner)
    (is-eq tx-sender (var-get contract-owner))
)

;; Validate immigration status
(define-private (is-valid-status (status uint))
    (or (is-eq status STATUS_PENDING)
        (is-eq status STATUS_APPROVED)
        (is-eq status STATUS_REJECTED)
        (is-eq status STATUS_EXPIRED)
        (is-eq status STATUS_UNDER_REVIEW)
        (is-eq status STATUS_SUSPENDED)
    )
)

;; Get next document index for an entry
(define-private (get-next-document-index (entry-id uint))
    (let ((current-count (default-to { count: u0 } (map-get? entry-document-count { entry-id: entry-id }))))
        (get count current-count)
    )
)

;; Get next status history index for an entry
(define-private (get-next-history-index (entry-id uint))
    (let ((current-count (default-to { count: u0 } (map-get? entry-status-history-count { entry-id: entry-id }))))
        (get count current-count)
    )
)

;; Add status history entry
(define-private (add-status-history (entry-id uint) (old-status uint) (new-status uint) (reason (string-utf8 200)))
    (let ((history-index (get-next-history-index entry-id)))
        (begin
            (map-set status-history
                { entry-id: entry-id, history-index: history-index }
                {
                    old-status: old-status,
                    new-status: new-status,
                    changed-by: tx-sender,
                    changed-at: stacks-block-height,
                    reason: reason
                }
            )
            (map-set entry-status-history-count
                { entry-id: entry-id }
                { count: (+ history-index u1) }
            )
            (ok true)
        )
    )
)

;; ===========================================
;; AUTHORITY MANAGEMENT FUNCTIONS
;; ===========================================

;; Add new authorized official (only contract owner or admin)
(define-public (add-authority (official principal) (permissions uint) (department (string-ascii 100)))
    (begin
        (asserts! (or (is-contract-owner) (has-permission PERMISSION_ADMIN)) ERR_UNAUTHORIZED)
        (asserts! (is-none (map-get? authorities { official: official })) ERR_ALREADY_EXISTS)
        (map-set authorities
            { official: official }
            {
                permissions: permissions,
                authorized-by: tx-sender,
                authorized-at: stacks-block-height,
                active: true,
                department: department
            }
        )
        (ok true)
    )
)

;; Remove authority (deactivate)
(define-public (remove-authority (official principal))
    (begin
        (asserts! (or (is-contract-owner) (has-permission PERMISSION_ADMIN)) ERR_UNAUTHORIZED)
        (match (map-get? authorities { official: official })
            authority-data 
            (begin
                (map-set authorities
                    { official: official }
                    (merge authority-data { active: false })
                )
                (ok true)
            )
            ERR_NOT_FOUND
        )
    )
)

;; Update authority permissions
(define-public (update-authority-permissions (official principal) (new-permissions uint))
    (begin
        (asserts! (or (is-contract-owner) (has-permission PERMISSION_ADMIN)) ERR_UNAUTHORIZED)
        (match (map-get? authorities { official: official })
            authority-data 
            (begin
                (map-set authorities
                    { official: official }
                    (merge authority-data { permissions: new-permissions })
                )
                (ok true)
            )
            ERR_NOT_FOUND
        )
    )
)

;; ===========================================
;; IMMIGRATION ENTRY MANAGEMENT FUNCTIONS
;; ===========================================

;; Register new immigration entry
(define-public (register-immigration-entry 
    (applicant principal) 
    (full-name (string-ascii 100)) 
    (nationality (string-ascii 50))
    (expires-at (optional uint))
    (notes (string-utf8 500))
    )
    (let ((entry-id (var-get next-entry-id))
          (applicant-count (default-to { count: u0 } (map-get? applicant-entry-count { applicant: applicant }))))
        (begin
            (asserts! (has-permission PERMISSION_CREATE) ERR_UNAUTHORIZED)
            (asserts! (> (len full-name) u0) ERR_INVALID_PARAMETERS)
            (asserts! (> (len nationality) u0) ERR_INVALID_PARAMETERS)
            
            ;; Create immigration entry
            (map-set immigration-entries
                { entry-id: entry-id }
                {
                    applicant: applicant,
                    full-name: full-name,
                    nationality: nationality,
                    status: STATUS_PENDING,
                    created-at: stacks-block-height,
                    updated-at: stacks-block-height,
                    expires-at: expires-at,
                    case-officer: tx-sender,
                    notes: notes
                }
            )
            
            ;; Add to applicant entries mapping
            (map-set applicant-entries
                { applicant: applicant, entry-index: (get count applicant-count) }
                { entry-id: entry-id }
            )
            
            ;; Update applicant entry count
            (map-set applicant-entry-count
                { applicant: applicant }
                { count: (+ (get count applicant-count) u1) }
            )
            
            ;; Initialize document count
            (map-set entry-document-count
                { entry-id: entry-id }
                { count: u0 }
            )
            
            ;; Initialize status history count
            (map-set entry-status-history-count
                { entry-id: entry-id }
                { count: u0 }
            )
            
            ;; Increment next entry ID
            (var-set next-entry-id (+ entry-id u1))
            
            (ok entry-id)
        )
    )
)

;; Update immigration status
(define-public (update-immigration-status (entry-id uint) (new-status uint) (reason (string-utf8 200)))
    (begin
        (asserts! (has-permission PERMISSION_UPDATE) ERR_UNAUTHORIZED)
        (asserts! (is-valid-status new-status) ERR_INVALID_STATUS)
        
        (match (map-get? immigration-entries { entry-id: entry-id })
            entry-data
            (let ((old-status (get status entry-data)))
                (begin
                    ;; Add to status history
                    (unwrap-panic (add-status-history entry-id old-status new-status reason))
                    
                    ;; Update the entry
                    (map-set immigration-entries
                        { entry-id: entry-id }
                        (merge entry-data {
                            status: new-status,
                            updated-at: stacks-block-height
                        })
                    )
                    
                    (ok true)
                )
            )
            ERR_NOT_FOUND
        )
    )
)

;; Add document to immigration entry
(define-public (add-document 
    (entry-id uint) 
    (document-hash (buff 64)) 
    (document-type (string-ascii 50))
    )
    (let ((document-index (get-next-document-index entry-id))
          (current-count (default-to { count: u0 } (map-get? entry-document-count { entry-id: entry-id }))))
        (begin
            (asserts! (has-permission PERMISSION_UPDATE) ERR_UNAUTHORIZED)
            (asserts! (is-some (map-get? immigration-entries { entry-id: entry-id })) ERR_NOT_FOUND)
            (asserts! (< document-index MAX_DOCUMENTS_PER_ENTRY) ERR_INVALID_DOCUMENT)
            (asserts! (> (len document-hash) u0) ERR_INVALID_PARAMETERS)
            (asserts! (> (len document-type) u0) ERR_INVALID_PARAMETERS)
            
            ;; Add document
            (map-set entry-documents
                { entry-id: entry-id, document-index: document-index }
                {
                    document-hash: document-hash,
                    document-type: document-type,
                    uploaded-by: tx-sender,
                    uploaded-at: stacks-block-height,
                    verified: false,
                    verified-by: none,
                    verified-at: none
                }
            )
            
            ;; Update document count
            (map-set entry-document-count
                { entry-id: entry-id }
                { count: (+ (get count current-count) u1) }
            )
            
            (ok document-index)
        )
    )
)

;; Verify document
(define-public (verify-document (entry-id uint) (document-index uint))
    (begin
        (asserts! (has-permission PERMISSION_UPDATE) ERR_UNAUTHORIZED)
        
        (match (map-get? entry-documents { entry-id: entry-id, document-index: document-index })
            document-data
            (begin
                (map-set entry-documents
                    { entry-id: entry-id, document-index: document-index }
                    (merge document-data {
                        verified: true,
                        verified-by: (some tx-sender),
                        verified-at: (some stacks-block-height)
                    })
                )
                (ok true)
            )
            ERR_NOT_FOUND
        )
    )
)

;; ===========================================
;; QUERY FUNCTIONS (READ-ONLY)
;; ===========================================

;; Get immigration entry details
(define-read-only (get-immigration-entry (entry-id uint))
    (begin
        (asserts! (or (has-permission PERMISSION_VIEW) (is-contract-owner)) ERR_UNAUTHORIZED)
        (ok (map-get? immigration-entries { entry-id: entry-id }))
    )
)

;; Get document details
(define-read-only (get-document (entry-id uint) (document-index uint))
    (begin
        (asserts! (or (has-permission PERMISSION_VIEW) (is-contract-owner)) ERR_UNAUTHORIZED)
        (ok (map-get? entry-documents { entry-id: entry-id, document-index: document-index }))
    )
)

;; Get authority details
(define-read-only (get-authority (official principal))
    (begin
        (asserts! (or (has-permission PERMISSION_VIEW) (is-contract-owner) (is-eq tx-sender official)) ERR_UNAUTHORIZED)
        (ok (map-get? authorities { official: official }))
    )
)

;; Get status history
(define-read-only (get-status-history (entry-id uint) (history-index uint))
    (begin
        (asserts! (or (has-permission PERMISSION_VIEW) (is-contract-owner)) ERR_UNAUTHORIZED)
        (ok (map-get? status-history { entry-id: entry-id, history-index: history-index }))
    )
)

;; Get document count for entry
(define-read-only (get-entry-document-count (entry-id uint))
    (begin
        (asserts! (or (has-permission PERMISSION_VIEW) (is-contract-owner)) ERR_UNAUTHORIZED)
        (ok (default-to { count: u0 } (map-get? entry-document-count { entry-id: entry-id })))
    )
)

;; Get status history count for entry
(define-read-only (get-entry-status-history-count (entry-id uint))
    (begin
        (asserts! (or (has-permission PERMISSION_VIEW) (is-contract-owner)) ERR_UNAUTHORIZED)
        (ok (default-to { count: u0 } (map-get? entry-status-history-count { entry-id: entry-id })))
    )
)

;; Check if user has specific permission
(define-read-only (check-permission (official principal) (required-permission uint))
    (let ((authority (map-get? authorities { official: official })))
        (match authority
            auth-data (ok (and (get active auth-data) (>= (bit-and (get permissions auth-data) required-permission) required-permission)))
            (ok false)
        )
    )
)

;; Get contract owner
(define-read-only (get-contract-owner)
    (ok (var-get contract-owner))
)

;; Get next entry ID
(define-read-only (get-next-entry-id)
    (ok (var-get next-entry-id))
)
