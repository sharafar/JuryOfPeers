# JuryOfPeers

**Version:** 1.0.0

JuryOfPeers is a Stacks smart contract that provides transparent, on-chain selection mechanics for research publication slots and conference talk acceptance. It implements jury selection, submission review, and acceptance decisions using verifiable on-chain logic, ensuring fairness and auditability throughout the peer review process.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Architecture](#architecture)
- [Contract Functions](#contract-functions)
  - [Public Functions](#public-functions)
  - [Read-Only Functions](#read-only-functions)
- [Constants and Configuration](#constants-and-configuration)
- [Error Codes](#error-codes)
- [Installation](#installation)
- [Testing](#testing)
- [Deployment](#deployment)
- [Usage Workflow](#usage-workflow)
- [License](#license)

---

## Overview

Academic conferences and journal publications rely on peer review, but the selection process is often opaque. JuryOfPeers moves this process on-chain, providing:

- A public registry of qualified reviewers.
- Deterministic, pseudo-random jury selection seeded with on-chain data.
- Scored reviews with acceptance thresholds.
- Full auditability of every vote and decision.

All state is stored on the Stacks blockchain, making the review process transparent and tamper-resistant.

---

## Features

- **Reviewer Registration** -- Anyone can register as a reviewer with a name and area of expertise. Each reviewer is assigned a unique index used during jury selection.
- **Session Management** -- Organizers create review sessions representing a conference track, journal issue, or any selection round. Each session has a configurable number of available slots.
- **Proposal Submission** -- Authors submit proposals (papers or talks) to open sessions. Each submission includes a title and a SHA-256 content hash referencing off-chain materials. One submission per author per session is enforced.
- **Transparent Jury Selection** -- A panel of 5 jurors is selected from the reviewer pool using a pseudo-random algorithm seeded with caller-provided entropy and the current block height. The selection is deterministic and verifiable by any observer.
- **Scored Voting** -- Assigned jurors score submissions on a scale of 1 to 10 and attach an optional comment hash. Each juror may vote only once per submission.
- **Automated Acceptance** -- Submissions are finalized by computing the average score across all votes. Submissions meeting or exceeding the acceptance threshold (6 out of 10) are marked as accepted.
- **Duplicate Prevention** -- Authors cannot submit more than once per session. Jurors cannot vote twice on the same submission.

---

## Architecture

The contract uses the following data structures:

| Data Structure | Type | Purpose |
|---|---|---|
| `reviewers` | Map | Stores reviewer profiles keyed by principal |
| `reviewer-by-index` | Map | Maps numeric index to reviewer principal for jury selection |
| `sessions` | Map | Stores review session metadata and status |
| `submissions` | Map | Stores proposal details, scores, and acceptance status |
| `author-session-submissions` | Map | Tracks one-submission-per-author-per-session constraint |
| `jury-assignments` | Map | Maps session ID and juror index to assigned principal |
| `session-jurors` | Map | Fast lookup for whether a principal is a juror in a session |
| `votes` | Map | Stores individual juror scores and comment hashes |
| `session-submission-count` | Map | Tracks number of submissions per session |

Session status progresses through three stages:

1. **Accepting** (`u0`) -- Open for proposal submissions.
2. **Reviewing** (`u1`) -- Jury has been selected; voting is in progress.
3. **Decided** (`u2`) -- Session is closed; all decisions are final.

---

## Contract Functions

### Public Functions

#### `register-reviewer`

```
(register-reviewer (name (string-ascii 64)) (expertise (string-ascii 128)))
```

Registers the caller as a reviewer in the global reviewer pool.

| Parameter | Type | Description |
|---|---|---|
| `name` | `string-ascii 64` | Display name of the reviewer |
| `expertise` | `string-ascii 128` | Area of expertise or keywords |

**Returns:** `(ok uint)` -- the reviewer's assigned index.

**Errors:** `ERR-ALREADY-REGISTERED` (u101), `ERR-INVALID-INPUT` (u113).

---

#### `create-session`

```
(create-session (title (string-ascii 128)) (slots uint))
```

Creates a new review session. Any principal can create a session and becomes its organizer.

| Parameter | Type | Description |
|---|---|---|
| `title` | `string-ascii 128` | Name of the session (e.g., conference track) |
| `slots` | `uint` | Number of available acceptance slots |

**Returns:** `(ok uint)` -- the new session ID.

**Errors:** `ERR-INVALID-INPUT` (u113).

---

#### `submit-proposal`

```
(submit-proposal (session-id uint) (title (string-ascii 128)) (content-hash (buff 32)))
```

Submits a proposal to an open session. The session must be in the Accepting status. Each author may submit only once per session.

| Parameter | Type | Description |
|---|---|---|
| `session-id` | `uint` | Target session ID |
| `title` | `string-ascii 128` | Title of the paper or talk |
| `content-hash` | `buff 32` | SHA-256 hash of the off-chain content |

**Returns:** `(ok uint)` -- the new submission ID.

**Errors:** `ERR-SESSION-NOT-FOUND` (u103), `ERR-SESSION-NOT-ACTIVE` (u105), `ERR-INVALID-INPUT` (u113), `ERR-ALREADY-SUBMITTED` (u114).

---

#### `select-jury`

```
(select-jury (session-id uint) (seed uint))
```

Selects a jury of 5 reviewers for the specified session using a pseudo-random algorithm. Only the session organizer or the contract owner may call this function. The session transitions from Accepting to Reviewing status.

| Parameter | Type | Description |
|---|---|---|
| `session-id` | `uint` | Target session ID |
| `seed` | `uint` | Entropy seed for pseudo-random jury selection |

**Returns:** `(ok true)` on success.

**Errors:** `ERR-SESSION-NOT-FOUND` (u103), `ERR-NOT-AUTHORIZED` (u100), `ERR-SESSION-NOT-ACTIVE` (u105), `ERR-JURY-ALREADY-SELECTED` (u111), `ERR-NOT-ENOUGH-REVIEWERS` (u112).

**Requirements:** At least 5 reviewers must be registered in the pool.

---

#### `cast-vote`

```
(cast-vote (submission-id uint) (score uint) (comment-hash (buff 32)))
```

Allows an assigned juror to score a submission. The session must be in Reviewing status. Scores must be between 1 and 10 inclusive.

| Parameter | Type | Description |
|---|---|---|
| `submission-id` | `uint` | Target submission ID |
| `score` | `uint` | Review score from 1 (lowest) to 10 (highest) |
| `comment-hash` | `buff 32` | SHA-256 hash of the reviewer's written comments (stored off-chain) |

**Returns:** `(ok true)` on success.

**Errors:** `ERR-SUBMISSION-NOT-FOUND` (u103), `ERR-SESSION-NOT-FOUND` (u104), `ERR-VOTING-CLOSED` (u109), `ERR-NOT-JUROR` (u107), `ERR-ALREADY-VOTED` (u106), `ERR-INVALID-SCORE` (u108).

---

#### `finalize-submission`

```
(finalize-submission (session-id uint) (submission-id uint))
```

Computes the average score for a submission and marks it as accepted or rejected. A submission is accepted if its average score is greater than or equal to the acceptance threshold (6). Only the session organizer or the contract owner may call this function.

| Parameter | Type | Description |
|---|---|---|
| `session-id` | `uint` | Session the submission belongs to |
| `submission-id` | `uint` | Target submission ID |

**Returns:** `(ok bool)` -- `true` if accepted, `false` if rejected.

**Errors:** `ERR-SESSION-NOT-FOUND` (u103, u104), `ERR-NOT-AUTHORIZED` (u100), `ERR-VOTING-CLOSED` (u109), `ERR-INVALID-INPUT` (u113), `ERR-VOTING-OPEN` (u110).

---

#### `close-session`

```
(close-session (session-id uint))
```

Closes a session, transitioning it from Reviewing to Decided status. Only the session organizer or the contract owner may call this function.

| Parameter | Type | Description |
|---|---|---|
| `session-id` | `uint` | Target session ID |

**Returns:** `(ok true)` on success.

**Errors:** `ERR-SESSION-NOT-FOUND` (u103), `ERR-NOT-AUTHORIZED` (u100), `ERR-SESSION-NOT-ACTIVE` (u105).

---

### Read-Only Functions

| Function | Parameters | Returns | Description |
|---|---|---|---|
| `get-session` | `session-id: uint` | `optional` session tuple | Retrieve full session details |
| `get-submission` | `submission-id: uint` | `optional` submission tuple | Retrieve full submission details |
| `get-reviewer` | `reviewer: principal` | `optional` reviewer tuple | Retrieve a reviewer's profile |
| `is-juror` | `session-id: uint, juror: principal` | `bool` | Check if a principal is on the jury for a session |
| `get-jury-member` | `session-id: uint, juror-index: uint` | `optional principal` | Get the juror assigned at a specific index (0-4) |
| `get-vote` | `juror: principal, submission-id: uint` | `optional` vote tuple | Retrieve a specific vote |
| `get-session-count` | none | `uint` | Total number of sessions created |
| `get-submission-count` | none | `uint` | Total number of submissions across all sessions |
| `get-reviewer-count` | none | `uint` | Total number of registered reviewers |
| `get-session-submission-count` | `session-id: uint` | `uint` | Number of submissions for a specific session |
| `get-submission-avg-score` | `submission-id: uint` | `(response uint uint)` | Average score for a submission; returns 0 if no votes |

---

## Constants and Configuration

| Constant | Value | Description |
|---|---|---|
| `JURY-SIZE` | `u5` | Number of jurors selected per session |
| `ACCEPTANCE-THRESHOLD` | `u6` | Minimum average score (out of 10) required for acceptance |
| `STATUS-ACCEPTING` | `u0` | Session is open for submissions |
| `STATUS-REVIEWING` | `u1` | Jury selected; voting in progress |
| `STATUS-DECIDED` | `u2` | Session closed; decisions finalized |

---

## Error Codes

| Code | Constant | Description |
|---|---|---|
| u100 | `ERR-NOT-AUTHORIZED` | Caller is not the organizer or contract owner |
| u101 | `ERR-ALREADY-REGISTERED` | Reviewer is already registered |
| u102 | `ERR-NOT-REGISTERED` | Reviewer is not registered |
| u103 | `ERR-SUBMISSION-NOT-FOUND` | Submission ID does not exist |
| u104 | `ERR-SESSION-NOT-FOUND` | Session ID does not exist |
| u105 | `ERR-SESSION-NOT-ACTIVE` | Session is not in the expected status |
| u106 | `ERR-ALREADY-VOTED` | Juror has already voted on this submission |
| u107 | `ERR-NOT-JUROR` | Caller is not an assigned juror for this session |
| u108 | `ERR-INVALID-SCORE` | Score is outside the valid range (1-10) |
| u109 | `ERR-VOTING-CLOSED` | Session is not in Reviewing status |
| u110 | `ERR-VOTING-OPEN` | No votes have been cast yet |
| u111 | `ERR-JURY-ALREADY-SELECTED` | Jury has already been selected for this session |
| u112 | `ERR-NOT-ENOUGH-REVIEWERS` | Fewer than 5 reviewers are registered |
| u113 | `ERR-INVALID-INPUT` | Input validation failed (empty string or zero value) |
| u114 | `ERR-ALREADY-SUBMITTED` | Author has already submitted to this session |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) (v2.0 or later)
- [Stacks CLI](https://docs.stacks.co/references/stacks-cli) (for mainnet/testnet deployment)
- Node.js 18+ (optional, for integration testing)

### Project Setup

1. Create a new Clarinet project:

```bash
clarinet new jury-of-peers
cd jury-of-peers
```

2. Create the contract file:

```bash
clarinet contract new jury-of-peers
```

3. Replace the contents of `contracts/jury-of-peers.clar` with the JuryOfPeers contract source code.

4. Verify the contract compiles:

```bash
clarinet check
```

---

## Testing

### Run Unit Tests with Clarinet

Create test files under the `tests/` directory. Clarinet supports tests written in TypeScript using the Clarinet SDK.

```bash
clarinet test
```

### Interactive Console

Launch the Clarinet console to interact with the contract in a local simulated environment:

```bash
clarinet console
```

Example console session:

```clarity
;; Register two reviewers
(contract-call? .jury-of-peers register-reviewer "Alice" "machine-learning")
(contract-call? .jury-of-peers register-reviewer "Bob" "distributed-systems")

;; Create a session
(contract-call? .jury-of-peers create-session "ICML 2026 Workshop" u10)

;; Check session details
(contract-call? .jury-of-peers get-session u0)
```

---

## Deployment

### Testnet Deployment

1. Configure your deployment plan in `settings/Devnet.toml` or generate a testnet deployment plan:

```bash
clarinet deployments generate --testnet
```

2. Review and edit `deployments/default.testnet-plan.yaml` to confirm the deployer address and contract name.

3. Apply the deployment:

```bash
clarinet deployments apply --testnet
```

4. Monitor the transaction on the [Stacks Explorer](https://explorer.stacks.co/?chain=testnet).

### Mainnet Deployment

1. Generate a mainnet deployment plan:

```bash
clarinet deployments generate --mainnet
```

2. Review `deployments/default.mainnet-plan.yaml` carefully. Confirm the deployer wallet, contract name, and any cost estimates.

3. Apply the deployment:

```bash
clarinet deployments apply --mainnet
```

Ensure the deployer wallet has sufficient STX to cover transaction fees.

---

## Usage Workflow

A typical end-to-end workflow proceeds as follows:

1. **Register reviewers.** At least 5 principals call `register-reviewer` to join the reviewer pool.

2. **Create a session.** An organizer calls `create-session` with a title and the number of available slots.

3. **Submit proposals.** Authors call `submit-proposal` with their paper or talk title and a content hash.

4. **Select the jury.** The organizer calls `select-jury` with a seed value. Five jurors are pseudo-randomly selected from the reviewer pool. The session transitions to Reviewing status.

5. **Cast votes.** Each assigned juror calls `cast-vote` for each submission, providing a score (1-10) and an optional comment hash.

6. **Finalize submissions.** The organizer calls `finalize-submission` for each submission. The contract computes the average score and marks the submission as accepted or rejected based on the threshold.

7. **Close the session.** The organizer calls `close-session` to transition the session to Decided status.

All actions and outcomes are recorded on-chain and can be independently verified by any observer.

---

## License

This project is provided as-is. See the repository for license details.