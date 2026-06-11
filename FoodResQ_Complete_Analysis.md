# FoodResQ Connect Feed — Complete Technical Analysis

> **Analysed by:** Senior Software Architect  
> **Based on:** Full source-code inspection of `c:\foodresq\foodresq-connect-feed-main`  
> **Stack:** Spring Boot 3 (Java 21) · React + Vite (TypeScript) · MySQL / H2

---

## 1. Project Overview

### Purpose
FoodResQ Connect Feed is a **food rescue / redistribution web platform** built as an IBM Internship project. It acts as a digital bridge between food donors and food-distribution organisations.

### Problem It Solves
Every day, restaurants, caterers, hotels, and individuals discard large quantities of safe, edible food simply because it is surplus. At the same time, NGOs and charities struggle to locate and collect food for people in need. FoodResQ solves the coordination problem by providing:

- A marketplace where donors post surplus food in real-time.
- A discovery feed where NGOs browse and claim food before it expires.
- A request/approval workflow to coordinate physical pickup.
- Automatic expiry detection so stale listings never clog the feed.

### Key Stakeholders
| Stakeholder | Role in System |
|---|---|
| **Donors** | Restaurants, hotels, caterers, individuals who post surplus food |
| **Organisations (NGOs)** | Charities, food banks that claim and distribute food |
| **System (Scheduler)** | Automated background job that expires overdue listings |

---

## 2. User Roles

Defined in [`Role.java`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/entity/Role.java):

```java
public enum Role { DONOR, ORGANIZATION }
```

### DONOR
- **Who they are:** Restaurants, caterers, event managers, individual food providers.
- **Profile stored in:** `donors` table (linked to `users` via 1-to-1).
- **Capabilities:**
  - Create, edit, delete their own food donation listings.
  - View only their own listings (filtered in `DonationService.getDonations()`).
  - View all incoming requests for their donations.
  - Accept, reject, or mark a request as completed.
- **Cannot:** Browse other donors' listings, claim food.

### ORGANIZATION
- **Who they are:** NGOs, charities, food banks, community kitchens.
- **Profile stored in:** `organizations` table (linked to `users` via 1-to-1).
- **Additional field:** `verified` (boolean, default false) — currently a flag for future verification flows.
- **Capabilities:**
  - Browse the public feed of available donations.
  - View donation detail and request food from it.
  - Track the status of their own requests.
  - Submit post-completion feedback (rating + comment).
- **Cannot:** Create donations, manage other organisations' requests.

### Role Hierarchy
There is no super-admin role in the current codebase. Access is flat and enforced entirely by `@PreAuthorize` annotations on controllers.

---

## 3. Complete End-to-End Workflow

### 3.1 Registration Flow
1. User visits `/register` → [`Register.tsx`](file:///c:/foodresq/foodresq-connect-feed-main/src/pages/Register.tsx).
2. Fills in: name, email, password (≥6 chars), phone, **role** (DONOR / ORGANIZATION), organization name, address, city.
3. `authService.register()` in [`auth.service.ts`](file:///c:/foodresq/foodresq-connect-feed-main/src/services/auth.service.ts) POSTs to `/api/auth/register`.
4. [`AuthController.register()`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/controller/AuthController.java) delegates to [`AuthService.register()`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/service/AuthService.java).
5. Email uniqueness checked. `User` entity created with BCrypt-hashed password.
6. Depending on role, a `Donor` or `Organization` profile is created and linked.
7. JWT token generated immediately. `AuthResponse { token, user }` returned.
8. Frontend stores token in `localStorage` (`foodresq_token`) via [`auth-storage.ts`](file:///c:/foodresq/foodresq-connect-feed-main/src/lib/auth-storage.ts).
9. User redirected to `/donor` or `/org` based on role.

### 3.2 Login Flow
1. User visits `/login` → [`Login.tsx`](file:///c:/foodresq/foodresq-connect-feed-main/src/pages/Login.tsx).
2. `authService.login()` POSTs email + password to `/api/auth/login`.
3. [`AuthService.login()`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/service/AuthService.java#L71) uses Spring `AuthenticationManager` to authenticate credentials.
4. On success, generates JWT → returns `AuthResponse`.
5. Token stored, user redirected to their dashboard.

### 3.3 Session Persistence
- On page load, [`AuthContext`](file:///c:/foodresq/foodresq-connect-feed-main/src/contexts/AuthContext.tsx) checks for a stored token.
- If found, calls `GET /api/auth/me` to re-hydrate user data.
- On a 401 response, `onUnauthorized` handler fires → clears token → redirects to `/login`.

### 3.4 Food Donation Creation Flow (DONOR)
1. Donor navigates to `/donor/donations/new` → [`DonationFormPage.tsx`](file:///c:/foodresq/foodresq-connect-feed-main/src/pages/app/DonationFormPage.tsx).
2. Fills form: title, description, food type, quantity, pickup location, expiry datetime, optional image.
3. Form validated with `zod` schema.
4. `donationsService.create(FormData)` POSTs as `multipart/form-data` to `/api/donations`.
5. [`DonationController`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/controller/DonationController.java) (requires `ROLE_DONOR`) delegates to [`DonationService.createDonation()`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/service/DonationService.java#L51).
6. [`FileStorageService`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/service/FileStorageService.java) stores image with a UUID filename in `backend/uploads/`.
7. `FoodDonation` saved with status `AVAILABLE`, `remainingQuantity = quantity`.
8. `DonationResponse` returned with computed `priority` and `expiresInSeconds`.
9. React Query cache invalidated; user redirected to donation detail.

### 3.5 NGO Food Discovery & Claiming Flow (ORGANIZATION)
1. Organisation browses `/org/donations` → [`DonationsListPage.tsx`](file:///c:/foodresq/foodresq-connect-feed-main/src/pages/app/DonationsListPage.tsx).
2. `GET /api/donations?foodType=X&city=Y&page=0` returns **only** `AVAILABLE` and `REQUESTED` donations with `expiryTime > now` and `remainingQuantity > 0` (from `findDiscoverable()` JPQL query in [`FoodDonationRepository`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/repository/FoodDonationRepository.java)).
3. Sorted ascending by `expiryTime` so most-urgent food appears first.
4. Each listing shows **priority badge** (CRITICAL/HIGH/NORMAL/LOW) computed by [`DonationPriorityCalculator`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/util/DonationPriorityCalculator.java) based on hours remaining.
5. Org clicks a listing → `/org/donations/:id` → [`OrgDonationDetailPage.tsx`](file:///c:/foodresq/foodresq-connect-feed-main/src/pages/app/OrgDonationDetailPage.tsx).
6. Org enters quantity and optional message → clicks "Submit request".
7. `requestsService.create()` POSTs to `/api/requests`.

### 3.6 Request Creation & Validation (backend)
[`FoodRequestService.createRequest()`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/service/FoodRequestService.java#L42):
1. Check donation is not expired.
2. Check status is `AVAILABLE` or `REQUESTED`.
3. Check `quantityRequested ≤ remainingQuantity`.
4. Check organisation does not already have an active (PENDING/ACCEPTED) request for the same donation.
5. Create `FoodRequest` with status `PENDING`.
6. Deduct `quantityRequested` from `remainingQuantity`.
7. If donation was `AVAILABLE`, transition to `REQUESTED`.

### 3.7 Donor Approval Flow
1. Donor opens `/donor/requests` → [`DonorRequestsPage.tsx`](file:///c:/foodresq/foodresq-connect-feed-main/src/pages/app/DonorRequestsPage.tsx) — lists all incoming requests for their donations.
2. **Accept** a request → `PUT /api/requests/{id}/accept` → [`FoodRequestService.acceptRequest()`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/service/FoodRequestService.java#L106):
   - All other PENDING requests for the same donation are **auto-rejected** and their quantity returned to `remainingQuantity`.
   - This request → `ACCEPTED`. Donation → `APPROVED`.
3. **Reject** a request → `PUT /api/requests/{id}/reject` → [`FoodRequestService.rejectRequest()`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/service/FoodRequestService.java#L135):
   - Quantity returned. If no other active requests remain, donation reverts to `AVAILABLE`.

### 3.8 Pickup & Completion Flow
1. Once physical pickup is arranged, Donor clicks "Mark completed" → `PUT /api/requests/{id}/complete` → [`FoodRequestService.completeRequest()`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/service/FoodRequestService.java#L164).
   - Request → `COMPLETED`. Donation → `COMPLETED`. `remainingQuantity = 0`.
2. Only the donor who owns the donation can complete the request.

### 3.9 Feedback Flow (ORGANIZATION only)
1. After a request reaches `COMPLETED`, a feedback form appears in [`OrgRequestsPage.tsx`](file:///c:/foodresq/foodresq-connect-feed-main/src/pages/app/OrgRequestsPage.tsx) via the `FeedbackSection` component.
2. `feedbackService.create()` POSTs to `/api/feedbacks`.
3. [`FeedbackService.createFeedback()`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/service/FeedbackService.java#L27) validates:
   - Caller must be the requesting organisation.
   - Request must be `COMPLETED`.
   - Feedback can only be submitted once per request.
4. Rating (1–5) + optional comment stored in `feedbacks` table.
5. Both donor and org can read back the feedback via `GET /api/feedbacks/request/{requestId}`.

### 3.10 Automatic Expiry Flow
- [`DonationExpiryScheduler`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/scheduler/DonationExpiryScheduler.java) runs every 15 minutes (`@Scheduled(cron = "0 */15 * * * *")`).
- Calls [`DonationExpiryService.runExpiryPass()`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/service/DonationExpiryService.java):
  1. Finds IDs of `AVAILABLE` or `REQUESTED` donations past their `expiryTime`.
  2. Bulk-rejects any PENDING requests for those donations.
  3. Bulk-marks those donations as `EXPIRED`.

---

## 4. Detailed Module Breakdown

### 4.1 Authentication Module
| Item | Detail |
|---|---|
| **Purpose** | Register, login, session validation |
| **Controller** | [`AuthController`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/controller/AuthController.java) — `/api/auth/**` |
| **Service** | [`AuthService`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/service/AuthService.java) |
| **Entities** | `User`, `Donor`, `Organization` |
| **DB Tables** | `users`, `donors`, `organizations` |
| **DTOs** | `RegisterRequest`, `LoginRequest`, `AuthResponse`, `UserResponse` |

### 4.2 Donation Module
| Item | Detail |
|---|---|
| **Purpose** | CRUD for food donations; paginated/filtered discovery feed |
| **Controller** | [`DonationController`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/controller/DonationController.java) — `/api/donations/**` |
| **Services** | [`DonationService`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/service/DonationService.java), [`FileStorageService`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/service/FileStorageService.java) |
| **Entity** | `FoodDonation` |
| **Enums** | `DonationStatus`, `DonationPriority` |
| **Repository** | [`FoodDonationRepository`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/repository/FoodDonationRepository.java) |
| **DB Tables** | `food_donations` |
| **DTOs** | `DonationRequest`, `DonationResponse` |

### 4.3 Food Request Module
| Item | Detail |
|---|---|
| **Purpose** | NGO requests food; donor accept/reject/complete workflow |
| **Controller** | [`RequestController`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/controller/RequestController.java) — `/api/requests/**` |
| **Service** | [`FoodRequestService`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/service/FoodRequestService.java) |
| **Entities** | `FoodRequest`, `FoodDonation`, `Organization`, `Donor` |
| **Enum** | `RequestStatus` |
| **Repository** | [`FoodRequestRepository`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/repository/FoodRequestRepository.java) |
| **DB Tables** | `food_requests` |
| **DTOs** | `FoodRequestCreateDto`, `FoodRequestResponse` |

### 4.4 Feedback Module
| Item | Detail |
|---|---|
| **Purpose** | Post-delivery quality feedback from organisations |
| **Controller** | [`FeedbackController`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/controller/FeedbackController.java) — `/api/feedbacks/**` |
| **Service** | [`FeedbackService`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/service/FeedbackService.java) |
| **Entity** | `Feedback` |
| **Repository** | [`FeedbackRepository`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/repository/FeedbackRepository.java) |
| **DB Tables** | `feedbacks` |
| **DTOs** | `FeedbackRequest`, `FeedbackResponse` |

### 4.5 Expiry Automation Module
| Item | Detail |
|---|---|
| **Purpose** | Background cleanup of expired donation listings |
| **Scheduler** | [`DonationExpiryScheduler`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/scheduler/DonationExpiryScheduler.java) — cron `0 */15 * * * *` |
| **Service** | [`DonationExpiryService`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/service/DonationExpiryService.java) |
| **Repositories** | `FoodDonationRepository`, `FoodRequestRepository` |

---

## 5. Backend Architecture

### 5.1 Package Structure
```
com.foodresq
├── FoodResqApplication.java       ← Spring Boot entry point
├── config/
│   ├── PageableConfig.java        ← Max page size limit
│   ├── SchedulingConfig.java      ← @EnableScheduling
│   ├── TimeConfig.java            ← Clock bean for testability
│   └── WebConfig.java             ← Static file handler for /uploads/**
├── controller/
│   ├── AuthController.java
│   ├── DonationController.java
│   ├── FeedbackController.java
│   └── RequestController.java
├── dto/
│   ├── ApiResponse.java            ← Generic wrapper { success, message, data }
│   ├── AuthResponse.java
│   ├── DonationRequest / Response
│   ├── FeedbackRequest / Response
│   ├── FoodRequestCreateDto / Response
│   ├── LoginRequest, RegisterRequest
│   └── UserResponse
├── entity/
│   ├── Donor, Organization, User
│   ├── FoodDonation, FoodRequest, Feedback
│   └── enums: DonationStatus, DonationPriority, RequestStatus, Role
├── exception/
│   ├── BadRequestException        ← 400
│   ├── ResourceNotFoundException  ← 404
│   ├── UnauthorizedException      ← 403
│   └── GlobalExceptionHandler     ← @RestControllerAdvice
├── repository/
│   ├── DonorRepository, OrganizationRepository, UserRepository
│   ├── FoodDonationRepository     ← custom JPQL queries
│   ├── FoodRequestRepository      ← custom bulk-update JPQL
│   └── FeedbackRepository
├── scheduler/
│   └── DonationExpiryScheduler
├── security/
│   ├── CustomUserDetailsService   ← loads user by email
│   ├── JwtAuthFilter              ← OncePerRequestFilter
│   ├── JwtService                 ← generate / validate / extract JWT
│   └── SecurityConfig             ← SecurityFilterChain, CORS, BCrypt
├── service/
│   ├── AuthService
│   ├── DonationExpiryService
│   ├── DonationService
│   ├── FeedbackService
│   ├── FileStorageService
│   └── FoodRequestService
└── util/
    ├── DateTimeUtils
    ├── DonationPriorityCalculator ← CRITICAL/HIGH/NORMAL/LOW from hours
    └── FoodResqConstants          ← page size, expiry warning threshold
```

### 5.2 Layers

**Controller Layer** — thin, delegates all logic to services. Uses `@PreAuthorize` for method-level RBAC.

**Service Layer** — all business logic. Validates ownership, status transitions, expiry.

**Repository Layer** — Spring Data JPA. Custom JPQL for complex filtering and bulk updates.

**Security Layer** — Stateless JWT. Every request except `/api/auth/**` and `/uploads/**` requires a valid Bearer token.

---

## 6. Frontend Architecture

### 6.1 Page Structure

| Route | Page | Role |
|---|---|---|
| `/` | `Index.tsx` | Public landing |
| `/about` | `About.tsx` | Public |
| `/how-it-works` | `HowItWorks.tsx` | Public |
| `/partners` | `Partners.tsx` | Public |
| `/contact` | `Contact.tsx` | Public |
| `/register` | `Register.tsx` | Public |
| `/login` | `Login.tsx` | Public |
| `/donor` | `DonorHome.tsx` | DONOR (protected) |
| `/donor/donations` | `DonationsListPage.tsx` | DONOR |
| `/donor/donations/new` | `DonationFormPage.tsx` | DONOR |
| `/donor/donations/:id` | `DonorDonationDetailPage.tsx` | DONOR |
| `/donor/donations/:id/edit` | `DonationFormPage.tsx` | DONOR |
| `/donor/requests` | `DonorRequestsPage.tsx` | DONOR |
| `/org` | `OrgHome.tsx` | ORGANIZATION (protected) |
| `/org/donations` | `DonationsListPage.tsx` | ORGANIZATION |
| `/org/donations/:id` | `OrgDonationDetailPage.tsx` | ORGANIZATION |
| `/org/requests` | `OrgRequestsPage.tsx` | ORGANIZATION |

### 6.2 State Management
- **Server state:** TanStack React Query (`@tanstack/react-query`) — caching, background refetch, mutation invalidation.
- **Auth state:** React Context ([`AuthContext.tsx`](file:///c:/foodresq/foodresq-connect-feed-main/src/contexts/AuthContext.tsx)) — token presence, user object, login/logout/register helpers.
- **Local UI state:** `useState` hooks within components.
- **Form state:** `react-hook-form` + `zod` for validation.

### 6.3 API Integration
- All HTTP calls go through [`api-client.ts`](file:///c:/foodresq/foodresq-connect-feed-main/src/lib/api-client.ts) (`apiRequest<T>` generic fetch wrapper).
- Automatically attaches `Authorization: Bearer <token>` header.
- On 401, calls `onUnauthorized` handler → clears token → redirects to login.
- Vite dev server proxies `/api/**` and `/uploads/**` to the Spring Boot backend (port configured via `VITE_BACKEND_PROXY_TARGET`).

### 6.4 Service Layer (Frontend)
| File | Purpose |
|---|---|
| [`auth.service.ts`](file:///c:/foodresq/foodresq-connect-feed-main/src/services/auth.service.ts) | register, login, me |
| [`donations.service.ts`](file:///c:/foodresq/foodresq-connect-feed-main/src/services/donations.service.ts) | list, getById, create, update, remove |
| [`requests.service.ts`](file:///c:/foodresq/foodresq-connect-feed-main/src/services/requests.service.ts) | create, myRequests, accept, reject, complete |
| [`feedback.service.ts`](file:///c:/foodresq/foodresq-connect-feed-main/src/services/feedback.service.ts) | create, getByRequestId |

---

## 7. Database Analysis

### Tables & Entities

#### `users`
| Column | Type | Constraints |
|---|---|---|
| id | BIGINT | PK, AUTO_INCREMENT |
| name | VARCHAR | NOT NULL |
| email | VARCHAR | NOT NULL, UNIQUE |
| password | VARCHAR | NOT NULL (BCrypt hash) |
| phone | VARCHAR | nullable |
| role | VARCHAR(20) | NOT NULL — `DONOR` / `ORGANIZATION` |
| created_at | DATETIME | NOT NULL, set on insert |

#### `donors`
| Column | Type | Constraints |
|---|---|---|
| id | BIGINT | PK, AUTO_INCREMENT |
| user_id | BIGINT | FK → users.id, NOT NULL, UNIQUE |
| organization_name | VARCHAR | NOT NULL |
| address | VARCHAR | NOT NULL |
| city | VARCHAR | NOT NULL |

#### `organizations`
| Column | Type | Constraints |
|---|---|---|
| id | BIGINT | PK, AUTO_INCREMENT |
| user_id | BIGINT | FK → users.id, NOT NULL, UNIQUE |
| organization_name | VARCHAR | NOT NULL |
| address | VARCHAR | NOT NULL |
| city | VARCHAR | NOT NULL |
| verified | BOOLEAN | NOT NULL, default false |

#### `food_donations`
| Column | Type | Constraints |
|---|---|---|
| id | BIGINT | PK |
| donor_id | BIGINT | FK → donors.id, NOT NULL |
| title | VARCHAR | NOT NULL |
| description | VARCHAR(1000) | nullable |
| food_type | VARCHAR | NOT NULL |
| quantity | INT | NOT NULL |
| remaining_quantity | INT | NOT NULL |
| pickup_location | VARCHAR | NOT NULL |
| expiry_time | DATETIME | NOT NULL |
| image_url | VARCHAR | nullable |
| status | VARCHAR(20) | NOT NULL — see DonationStatus enum |
| created_at | DATETIME | NOT NULL |
| updated_at | DATETIME | NOT NULL |

#### `food_requests`
| Column | Type | Constraints |
|---|---|---|
| id | BIGINT | PK |
| donation_id | BIGINT | FK → food_donations.id, NOT NULL |
| organization_id | BIGINT | FK → organizations.id, NOT NULL |
| message | VARCHAR(1000) | nullable |
| quantity_requested | INT | NOT NULL |
| status | VARCHAR(20) | NOT NULL — see RequestStatus enum |
| created_at | DATETIME | NOT NULL |
| updated_at | DATETIME | NOT NULL |

#### `feedbacks`
| Column | Type | Constraints |
|---|---|---|
| id | BIGINT | PK |
| request_id | BIGINT | FK → food_requests.id, NOT NULL, UNIQUE |
| rating | INT | NOT NULL (1–5) |
| comment | VARCHAR(1000) | nullable |
| created_at | DATETIME | NOT NULL |

### Entity Relationships (ER Diagram)

```mermaid
erDiagram
    users {
        BIGINT id PK
        VARCHAR name
        VARCHAR email UK
        VARCHAR password
        VARCHAR phone
        VARCHAR role
        DATETIME created_at
    }
    donors {
        BIGINT id PK
        BIGINT user_id FK
        VARCHAR organization_name
        VARCHAR address
        VARCHAR city
    }
    organizations {
        BIGINT id PK
        BIGINT user_id FK
        VARCHAR organization_name
        VARCHAR address
        VARCHAR city
        BOOLEAN verified
    }
    food_donations {
        BIGINT id PK
        BIGINT donor_id FK
        VARCHAR title
        VARCHAR description
        VARCHAR food_type
        INT quantity
        INT remaining_quantity
        VARCHAR pickup_location
        DATETIME expiry_time
        VARCHAR image_url
        VARCHAR status
        DATETIME created_at
        DATETIME updated_at
    }
    food_requests {
        BIGINT id PK
        BIGINT donation_id FK
        BIGINT organization_id FK
        VARCHAR message
        INT quantity_requested
        VARCHAR status
        DATETIME created_at
        DATETIME updated_at
    }
    feedbacks {
        BIGINT id PK
        BIGINT request_id FK
        INT rating
        VARCHAR comment
        DATETIME created_at
    }

    users ||--o| donors : "1-to-1"
    users ||--o| organizations : "1-to-1"
    donors ||--o{ food_donations : "has many"
    food_donations ||--o{ food_requests : "receives many"
    organizations ||--o{ food_requests : "submits many"
    food_requests ||--o| feedbacks : "has at most 1"
```

---

## 8. API Documentation

All endpoints return `ApiResponse<T>`:
```json
{ "success": true, "message": "...", "data": { ... } }
```

### Auth Endpoints — `/api/auth`

| Method | URL | Auth | Purpose |
|---|---|---|---|
| POST | `/api/auth/register` | None | Register new user (DONOR or ORGANIZATION) |
| POST | `/api/auth/login` | None | Login with email + password |
| GET | `/api/auth/me` | Bearer JWT | Get current user profile |

**POST /api/auth/register — Request Body:**
```json
{
  "name": "string",
  "email": "string",
  "password": "string (min 6)",
  "phone": "string (optional)",
  "role": "DONOR | ORGANIZATION",
  "organizationName": "string",
  "address": "string",
  "city": "string"
}
```
**Response:** `{ token: "JWT", user: UserResponse }`

**POST /api/auth/login — Request Body:**
```json
{ "email": "string", "password": "string" }
```
**Response:** `{ token: "JWT", user: UserResponse }`

---

### Donation Endpoints — `/api/donations`

| Method | URL | Auth | Purpose |
|---|---|---|---|
| POST | `/api/donations` | DONOR JWT | Create donation (multipart/form-data) |
| GET | `/api/donations` | Any JWT | List donations (role-filtered + paginated) |
| GET | `/api/donations/{id}` | Any JWT | Get single donation |
| PUT | `/api/donations/{id}` | DONOR JWT | Update donation (multipart/form-data) |
| DELETE | `/api/donations/{id}` | DONOR JWT | Delete donation (only if not in active request) |

**POST/PUT multipart fields:**
- `title` (required)
- `description`
- `foodType` (required)
- `quantity` (required, min 1)
- `pickupLocation` (required)
- `expiryTime` (ISO datetime, must be future)
- `image` (file, optional)

**GET /api/donations query params:**
- `foodType` — filter by food type (case-insensitive)
- `city` — filter by donor city (case-insensitive)
- `page`, `size` (default 20, max 100)
- `sort` — allowed fields: `expiryTime`, `createdAt`, `remainingQuantity`, `title`

---

### Request Endpoints — `/api/requests`

| Method | URL | Auth | Purpose |
|---|---|---|---|
| POST | `/api/requests` | ORGANIZATION JWT | Submit a food request for a donation |
| GET | `/api/requests/my` | Any JWT | List requests relevant to caller (role-based) |
| PUT | `/api/requests/{id}/accept` | DONOR JWT | Accept a pending request |
| PUT | `/api/requests/{id}/reject` | DONOR JWT | Reject a pending request |
| PUT | `/api/requests/{id}/complete` | DONOR JWT | Mark request as completed (pickup done) |

**POST /api/requests — Request Body:**
```json
{
  "donationId": 42,
  "quantityRequested": 10,
  "message": "We can pick up by 6pm"
}
```

---

### Feedback Endpoints — `/api/feedbacks`

| Method | URL | Auth | Purpose |
|---|---|---|---|
| POST | `/api/feedbacks` | ORGANIZATION JWT | Submit feedback for a completed request |
| GET | `/api/feedbacks/request/{requestId}` | DONOR or ORGANIZATION JWT | Get feedback for a specific request |

**POST /api/feedbacks — Request Body:**
```json
{
  "requestId": 7,
  "rating": 5,
  "comment": "Excellent coordination!"
}
```

---

### Static Files

| Method | URL | Auth |
|---|---|---|
| GET | `/uploads/{filename}` | None (public) |

---

## 9. UML Diagrams

### 9.1 Use Case Diagram

```mermaid
graph TD
    Donor((Donor))
    Org((Organisation))
    Scheduler((Scheduler))

    Donor --> UC1[Register as Donor]
    Donor --> UC2[Login]
    Donor --> UC3[Create Food Donation]
    Donor --> UC4[Edit / Delete Donation]
    Donor --> UC5[View Incoming Requests]
    Donor --> UC6[Accept Request]
    Donor --> UC7[Reject Request]
    Donor --> UC8[Mark Request Completed]
    Donor --> UC9[View Feedback]

    Org --> UC10[Register as Organisation]
    Org --> UC2
    Org --> UC11[Browse Available Donations]
    Org --> UC12[Filter by City / Food Type]
    Org --> UC13[View Donation Detail]
    Org --> UC14[Submit Food Request]
    Org --> UC15[Track Own Requests]
    Org --> UC16[Submit Post-Delivery Feedback]

    Scheduler --> UC17[Auto-Expire Stale Donations]
    Scheduler --> UC18[Bulk-Reject Pending Requests on Expiry]
```

---

### 9.2 Class Diagram

```mermaid
classDiagram
    class User {
        +Long id
        +String name
        +String email
        +String password
        +String phone
        +Role role
        +LocalDateTime createdAt
    }
    class Donor {
        +Long id
        +User user
        +String organizationName
        +String address
        +String city
    }
    class Organization {
        +Long id
        +User user
        +String organizationName
        +String address
        +String city
        +boolean verified
    }
    class FoodDonation {
        +Long id
        +Donor donor
        +String title
        +String description
        +String foodType
        +Integer quantity
        +Integer remainingQuantity
        +String pickupLocation
        +LocalDateTime expiryTime
        +String imageUrl
        +DonationStatus status
        +getRemainingQuantityEffective() int
    }
    class FoodRequest {
        +Long id
        +FoodDonation donation
        +Organization organization
        +String message
        +Integer quantityRequested
        +RequestStatus status
    }
    class Feedback {
        +Long id
        +FoodRequest foodRequest
        +Integer rating
        +String comment
        +LocalDateTime createdAt
    }
    class DonationStatus {
        <<enumeration>>
        AVAILABLE
        REQUESTED
        APPROVED
        COMPLETED
        EXPIRED
        CANCELLED
    }
    class RequestStatus {
        <<enumeration>>
        PENDING
        ACCEPTED
        REJECTED
        COMPLETED
    }
    class Role {
        <<enumeration>>
        DONOR
        ORGANIZATION
    }
    class DonationPriority {
        <<enumeration>>
        CRITICAL
        HIGH
        NORMAL
        LOW
    }

    User "1" --> "0..1" Donor : linked via
    User "1" --> "0..1" Organization : linked via
    Donor "1" --> "0..*" FoodDonation : posts
    FoodDonation "1" --> "0..*" FoodRequest : receives
    Organization "1" --> "0..*" FoodRequest : submits
    FoodRequest "1" --> "0..1" Feedback : has
    FoodDonation --> DonationStatus
    FoodDonation --> DonationPriority
    FoodRequest --> RequestStatus
    User --> Role
```

---

### 9.3 Activity Diagram — Complete Donation Lifecycle

```mermaid
flowchart TD
    A([Donor Registers]) --> B[Donor creates Donation\nstatus=AVAILABLE]
    B --> C{Scheduler runs\nevery 15 min}
    C -->|expiryTime passed| EXP[Donation → EXPIRED\nPending requests → REJECTED]
    C -->|not expired| D[Org browses feed\nfinds donation]
    D --> E[Org submits Request\nstatus=PENDING\nremainingQty decremented]
    E --> F{Donor reviews requests}
    F -->|Accept| G[Request → ACCEPTED\nDonation → APPROVED\nOther pending reqs → REJECTED]
    F -->|Reject| H[Request → REJECTED\nremainingQty restored\nDonation may revert to AVAILABLE]
    G --> I[Physical Pickup arranged]
    I --> J[Donor marks Complete\nRequest → COMPLETED\nDonation → COMPLETED\nremainingQty = 0]
    J --> K[Org submits Feedback\nrating + comment]
    K --> L([Lifecycle Complete])
    H --> D
    EXP --> L
```

---

### 9.4 Sequence Diagram — NGO Claiming Food

```mermaid
sequenceDiagram
    participant Browser as Org Browser
    participant React as React Frontend
    participant API as Spring Boot API
    participant DB as MySQL Database

    Browser->>React: Opens /org/donations
    React->>API: GET /api/donations (Bearer token)
    API->>DB: findDiscoverable(AVAILABLE|REQUESTED, now, ...)
    DB-->>API: List<FoodDonation>
    API-->>React: PagedResponse<DonationResponse>
    React-->>Browser: Renders donation cards with priority badges

    Browser->>React: Clicks a donation card
    React->>API: GET /api/donations/{id}
    API-->>React: DonationResponse
    React-->>Browser: Detail page with "Request" form

    Browser->>React: Fills qty + message, clicks "Submit"
    React->>API: POST /api/requests { donationId, qty, message }
    API->>API: Validate expiry, status, qty, no duplicate
    API->>DB: INSERT food_requests (PENDING)
    API->>DB: UPDATE food_donations SET remaining_qty -= qty, status=REQUESTED
    DB-->>API: Saved FoodRequest
    API-->>React: FoodRequestResponse
    React-->>Browser: Toast "Request sent"
```

---

### 9.5 Sequence Diagram — JWT Authentication Flow

```mermaid
sequenceDiagram
    participant Client
    participant JwtAuthFilter
    participant CustomUserDetailsService
    participant JwtService
    participant SecurityContext
    participant Controller

    Client->>JwtAuthFilter: HTTP Request + Authorization: Bearer <token>
    JwtAuthFilter->>JwtService: extractUsername(token)
    JwtService-->>JwtAuthFilter: email
    JwtAuthFilter->>CustomUserDetailsService: loadUserByUsername(email)
    CustomUserDetailsService-->>JwtAuthFilter: UserDetails (email, pwd, [ROLE_DONOR])
    JwtAuthFilter->>JwtService: isTokenValid(token, userDetails)
    JwtService-->>JwtAuthFilter: true
    JwtAuthFilter->>SecurityContext: setAuthentication(token)
    JwtAuthFilter->>Controller: doFilter → proceed
    Controller->>Controller: @PreAuthorize("hasRole('DONOR')") check
    Controller-->>Client: 200 OK Response
```

---

### 9.6 Component Diagram

```mermaid
graph TB
    subgraph "Browser (React SPA)"
        Pages["Pages\n(Donor/Org/Public)"]
        AuthCtx["AuthContext\n(session state)"]
        RQ["TanStack React Query\n(server state cache)"]
        Services["Frontend Services\nauth/donations/requests/feedback"]
        ApiClient["api-client.ts\n(fetch + JWT injection)"]
    end

    subgraph "Spring Boot Backend (port 8081)"
        Controllers["Controllers\nAuth/Donation/Request/Feedback"]
        Security["Security Layer\nJwtAuthFilter + SecurityConfig"]
        Services2["Service Layer\nBusiness Logic"]
        Repos["Repository Layer\nSpring Data JPA"]
        Scheduler["DonationExpiryScheduler\n(cron every 15min)"]
        FileStore["FileStorageService\n(local disk)"]
    end

    subgraph "Data"
        MySQL["MySQL DB\n(5 tables)"]
        Uploads["uploads/\n(image files)"]
    end

    Pages --> AuthCtx
    Pages --> RQ
    RQ --> Services
    Services --> ApiClient
    ApiClient -->|HTTP REST| Security
    Security --> Controllers
    Controllers --> Services2
    Services2 --> Repos
    Services2 --> FileStore
    Repos --> MySQL
    FileStore --> Uploads
    Scheduler --> Services2
```

---

### 9.7 Deployment Diagram

```mermaid
graph LR
    subgraph "Developer Machine"
        subgraph "Node Process (port 5173)"
            Vite["Vite Dev Server\n(React SPA)"]
        end
        subgraph "JVM Process (port 8081)"
            SpringBoot["Spring Boot App"]
            UploadDir["uploads/ directory"]
        end
        subgraph "MySQL Process (port 3306)"
            DB["MySQL Server\nDB: foodresq"]
        end
    end

    Browser["Web Browser"] -->|HTTP :5173| Vite
    Vite -->|proxy /api/**| SpringBoot
    Vite -->|proxy /uploads/**| SpringBoot
    SpringBoot -->|JDBC| DB
    SpringBoot -->|read/write| UploadDir
```

---

## 10. Food Donation Lifecycle — End-to-End Trace

```
DONOR (Restaurant "Taste of India")
  │
  ├─ Registers as DONOR, creates profile
  │   POST /api/auth/register → users + donors rows created
  │
  ├─ Creates donation: "30 biryani meals expiring tonight at 8 PM"
  │   POST /api/donations (multipart)
  │   → food_donations row: status=AVAILABLE, remaining_qty=30
  │   → Image stored in uploads/{uuid}.jpg
  │
  │   [Priority computed = CRITICAL (≤6 hrs)]
  │
ORGANIZATION (NGO "City Food Bank")
  │
  ├─ Browses /org/donations feed
  │   GET /api/donations → findDiscoverable returns the listing (AVAILABLE, not expired, qty>0)
  │
  ├─ Views detail, enters qty=20, message "We'll pick up at 7 PM"
  │   POST /api/requests { donationId: 1, quantityRequested: 20 }
  │   → food_requests row: status=PENDING
  │   → food_donations.remaining_qty = 10, status=REQUESTED
  │
DONOR (Reviews incoming requests)
  │
  ├─ Sees request from "City Food Bank" for 20 meals
  │   GET /api/requests/my → returns [{ org: "City Food Bank", qty: 20, status: PENDING }]
  │
  ├─ Clicks Accept
  │   PUT /api/requests/1/accept
  │   → request: status=ACCEPTED
  │   → donation: status=APPROVED
  │   → Any other PENDING requests auto-REJECTED (qty restored)
  │
  ├─ NGO picks up meals at 7 PM (physical event)
  │
  ├─ Donor clicks "Mark Completed"
  │   PUT /api/requests/1/complete
  │   → request: status=COMPLETED
  │   → donation: status=COMPLETED, remaining_qty=0
  │
ORGANIZATION (Post-delivery)
  │
  ├─ Feedback form appears on /org/requests
  │   POST /api/feedbacks { requestId: 1, rating: 5, comment: "Very fresh, on time!" }
  │   → feedbacks row created
  │
  └─ ✅ LIFECYCLE COMPLETE — 20 meals rescued from waste, distributed to people in need
```

---

## 11. Security Analysis

### 11.1 Authentication Mechanism
- **Type:** Stateless JWT (JSON Web Token).
- **Token generation:** [`JwtService.generateToken()`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/security/JwtService.java) — HMAC-SHA using `app.jwt.secret`, signed with `io.jsonwebtoken` (jjwt library).
- **Claims embedded:** `sub` (email), `role`, `iat`, `exp`.
- **Expiry:** Default 86,400,000 ms = **24 hours**.

### 11.2 Authorization Mechanism
- **Route-level:** `SecurityConfig` permits `/api/auth/**` and `/uploads/**` without auth; all else requires authentication.
- **Method-level (`@PreAuthorize`):**
  - `hasRole('DONOR')` → DonationController create/update/delete, RequestController accept/reject/complete.
  - `hasRole('ORGANIZATION')` → RequestController create, FeedbackController create.
- **Business-level:** Services additionally verify ownership (e.g., donor can only manage their own donations).

### 11.3 Password Handling
- Passwords hashed with `BCryptPasswordEncoder` (Spring default strength 10 rounds).
- Raw password never stored or logged.
- Login uses Spring `AuthenticationManager` → `DaoAuthenticationProvider` → BCrypt comparison.

### 11.4 Token Handling (Frontend)
- Stored in `localStorage` under key `foodresq_token`.
- Injected as `Authorization: Bearer <token>` in every protected request via `api-client.ts`.
- Cleared on logout or on any 401 response.

### 11.5 CORS
Configured in [`SecurityConfig.corsConfigurationSource()`](file:///c:/foodresq/foodresq-connect-feed-main/backend/src/main/java/com/foodresq/security/SecurityConfig.java#L82):
- Allowed origins: `localhost:5173`, `localhost:8080`, `127.0.0.1:5173`, `127.0.0.1:8080`.
- Allowed methods: GET, POST, PUT, DELETE, OPTIONS.

### 11.6 Potential Security Issues & Recommendations

| Issue | Detail | Recommendation |
|---|---|---|
| **localStorage JWT** | XSS attack can steal the token | Use `httpOnly` cookies instead |
| **Weak default JWT secret** | `foodresq-simple-college-project-secret-key-change-in-production` | Always use a strong, random 256-bit secret in production via env var |
| **No refresh token** | Token expires in 24h; user must re-login | Implement refresh token rotation |
| **No rate limiting** | Login endpoint can be brute-forced | Add Spring Security rate limiting or API gateway throttle |
| **CORS allows localhost** | Suitable for dev only | Restrict to production domain in prod profile |
| **CSRF disabled** | Safe for stateless JWT-only APIs; acceptable | Document explicitly |
| **No email verification** | Organisations can self-register without verification | Add email OTP or admin approval for organizations |
| **File upload validation** | Only checks MIME type, not file magic bytes | Add server-side byte-level validation |
| **SQL injection** | Spring Data JPA + JPQL with named params — safe | Already handled correctly |

---

## 12. Application Flowchart — Complete System

```mermaid
flowchart TD
    U([User visits site]) --> PUB[Public Pages:\n Landing / About / How It Works]
    PUB --> REG{Register or Login?}
    REG -->|Register| RFORM[Fill registration form\nChoose role: DONOR / ORG]
    RFORM --> RAPI[POST /api/auth/register]
    RAPI --> STORE[Store JWT in localStorage]
    REG -->|Login| LFORM[Fill login form]
    LFORM --> LAPI[POST /api/auth/login]
    LAPI --> STORE

    STORE --> ROLE{Role?}

    ROLE -->|DONOR| DBOARD[Donor Dashboard /donor]
    DBOARD --> DC1[Create new donation\n /donor/donations/new]
    DBOARD --> DC2[View my donations\n /donor/donations]
    DBOARD --> DC3[Manage requests\n /donor/requests]

    DC1 --> CAPI[POST /api/donations\nmultipart form + image]
    CAPI --> AVAIL[Donation created\nstatus=AVAILABLE]
    DC3 --> RLIST[GET /api/requests/my\nshows all incoming requests]
    RLIST --> ACTION{Donor action}
    ACTION -->|Accept| ACC[PUT .../accept\n→ APPROVED, others REJECTED]
    ACTION -->|Reject| REJ[PUT .../reject\n→ qty restored]
    ACTION -->|Complete| COMP[PUT .../complete\n→ COMPLETED]

    ROLE -->|ORGANIZATION| OBOARD[Org Dashboard /org]
    OBOARD --> OC1[Browse donations\n /org/donations]
    OBOARD --> OC2[View my requests\n /org/requests]

    OC1 --> FEED[GET /api/donations\nOnly AVAILABLE + REQUESTED\nnot expired, qty > 0]
    FEED --> DETAIL[Click donation → Detail page]
    DETAIL --> REQFORM[Enter qty + message\nClick Submit request]
    REQFORM --> RAPI2[POST /api/requests]
    RAPI2 --> PEND[Request status=PENDING]

    OC2 --> TRACK[Track request status\nPENDING / ACCEPTED / REJECTED / COMPLETED]
    TRACK -->|COMPLETED| FB[Submit Feedback\nPOST /api/feedbacks]

    AVAIL -->|15 min cron| EXP_CHK{expiryTime passed?}
    EXP_CHK -->|Yes| EXPIRE[Donation → EXPIRED\nPending requests → REJECTED]
    EXP_CHK -->|No| AVAIL

    COMP --> FB
    FB --> DONE([Lifecycle complete])
```

---

## 13. Project Presentation Summary (Viva / Interview)

**"FoodResQ Connect Feed is a food rescue platform that digitises the process of collecting and redistributing surplus food."**

### Elevator Pitch (30 seconds)
> "Every day, thousands of meals are wasted by restaurants and caterers while NGOs are struggling to find food for underprivileged communities. FoodResQ solves this coordination problem. Donors register and post surplus food with a title, quantity, expiry time, and photo. NGOs discover these listings sorted by urgency, request food, and once the donor approves, coordinate pickup. The system automatically expires stale listings every 15 minutes, and organisations can leave ratings after successful deliveries."

### Key Technical Points for Viva

1. **Architecture:** REST API backend (Spring Boot 3, Java 21) + SPA frontend (React + TypeScript + Vite).
2. **Authentication:** Stateless JWT with BCrypt passwords — no sessions, no cookies.
3. **Role-Based Access:** Two roles (DONOR, ORGANIZATION) enforced at both route and method level via Spring Security `@PreAuthorize`.
4. **Quantity Management:** `remainingQuantity` field enables partial claims — multiple NGOs can share one donation. On acceptance, others are auto-rejected.
5. **Priority System:** `DonationPriorityCalculator` converts hours-to-expiry into CRITICAL/HIGH/NORMAL/LOW badges — NGOs see most-urgent food first.
6. **Automated Expiry:** A cron job running every 15 minutes scans and bulk-expires listings, rejecting any pending requests.
7. **Image Uploads:** Multipart file upload with UUID-named storage in `backend/uploads/`, served as static resources at `/uploads/**`.
8. **Frontend State:** TanStack React Query handles all server state, enabling cache invalidation, background refetch, and optimistic loading.

---

## 14. Missing Features & Improvements

### Scalability Improvements
| Area | Issue | Solution |
|---|---|---|
| File Storage | Local disk `uploads/` doesn't scale | Migrate to Amazon S3 / Cloudinary |
| Database | Single MySQL instance | Add read replicas; migrate to managed RDS |
| Caching | No caching layer | Add Redis for frequently-read donation feeds |
| Session | No horizontal scaling concern (stateless JWT) | ✅ Already fine |
| Scheduler | Single-node cron | Use Quartz or distributed lock (ShedLock) for multi-instance deployments |

### Security Improvements
- Replace `localStorage` token with `httpOnly` cookies to prevent XSS theft.
- Add rate limiting on `/api/auth/login` and `/api/auth/register`.
- Implement refresh token rotation (short-lived access token + long-lived refresh token).
- Add email verification for organisations before they can claim food.
- Admin verification flow for the `organizations.verified` field (currently stored but never enforced).

### Additional Useful Features
- **Real-time Notifications:** WebSocket / Server-Sent Events to push alerts when a request is accepted/rejected.
- **Admin Dashboard:** CRUD management, analytics, user moderation, and verifying organisations.
- **Search & Map View:** Geolocation-based discovery — "show donations within 5 km".
- **Push Notifications / Email Alerts:** Notify NGOs when new food is posted in their city.
- **Donation Categories:** Structured food types (Cooked / Raw / Packaged / Beverages) with icons.
- **Impact Analytics:** Meals saved, kg of food rescued, CO₂ reduction dashboard.
- **Multi-language Support (i18n):** Reach more donors and NGOs in regional languages.
- **Mobile App:** React Native wrapper or PWA for field workers collecting food.
- **QR Code Pickup:** Generate a QR on acceptance; donor scans it at pickup to auto-complete.
- **Volunteer Coordination:** Third role — Volunteer — who can act as a delivery driver between donor and NGO.

---

## 15. Final Executive Summary

### For a Non-Technical Audience

Imagine a restaurant finishes its dinner service with 40 leftover meals. Normally, these would be thrown away. With FoodResQ, the restaurant's manager simply opens the app, takes a photo of the food, types in the quantity and when it expires (say, 10 PM tonight), and posts it.

On the other side, a soup kitchen is looking for food to serve tomorrow. They open the app and see a list of available food nearby, sorted by what expires soonest. They spot the 40 meals, choose to claim 30 of them, and send a message saying "We can pick up by 8 PM."

The restaurant gets a notification. They accept the request. The soup kitchen sends a volunteer to collect the food. Once the volunteer is back, the restaurant marks the delivery as complete. The soup kitchen can then rate the experience.

If the restaurant doesn't find a taker before 10 PM, the system automatically removes the listing so nobody wastes time trying to collect expired food.

### In numbers (design capacity)
- **Donors** can split a single large donation across multiple NGOs.
- **Listings** are automatically prioritised — food expiring within 6 hours appears as "CRITICAL".
- **Expiry cleanup** runs every 15 minutes automatically.
- **Feedback** creates a trust layer — donors can see which NGOs reliably show up.

This is a complete, working proof-of-concept that demonstrates how technology can create a real-world positive social impact by turning food waste into food rescue.
