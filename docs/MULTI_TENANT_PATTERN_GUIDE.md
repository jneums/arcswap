# Multi-Tenant MCP Server Pattern Guide

## Building Shared MCP Services with Principal-Based Segregation

This guide explains how to create multi-tenant MCP servers on the Internet Computer that serve multiple users/agents from a single canister, using principal-based data segregation for security and privacy.

---

## Table of Contents

1. [Overview](#overview)
2. [Multi-Tenant vs Provisioned Pattern](#multi-tenant-vs-provisioned-pattern)
3. [Architecture](#architecture)
4. [Key Components](#key-components)
5. [Data Segregation Strategies](#data-segregation-strategies)
6. [Step-by-Step Implementation](#step-by-step-implementation)
7. [Authentication & Authorization](#authentication--authorization)
8. [Storage Patterns](#storage-patterns)
9. [Security Considerations](#security-considerations)
10. [Scaling & Performance](#scaling--performance)
11. [Example: Multi-Tenant Task Manager](#example-multi-tenant-task-manager)
12. [Testing Multi-Tenancy](#testing-multi-tenancy)
13. [Migration from Provisioned to Multi-Tenant](#migration-from-provisioned-to-multi-tenant)
14. [Best Practices](#best-practices)
15. [References](#references)

---

## Overview

### What is Multi-Tenant MCP?

A multi-tenant MCP server is a single canister that serves multiple users/agents, where:

- **All logic lives in one canister** (not per-user canisters)
- **Data is segregated by principal ID** (caller identity)
- **Resources are shared** across tenants (cycles, memory, compute)
- **Isolation is enforced** through access control, not physical separation

### When to Use Multi-Tenant

✅ **Good Use Cases:**
- Task/todo management systems
- Note-taking applications
- Personal knowledge bases
- Calendar/scheduling tools
- Settings/preference storage
- Analytics dashboards
- Notification systems

❌ **Not Ideal For:**
- Applications requiring custody of tokens/NFTs
- High-security financial operations
- Per-user smart contract deployments
- Applications needing isolated upgrade cycles
- Services with wildly different per-user configurations

---

## Multi-Tenant vs Provisioned Pattern

### Provisioned Pattern (Wrapper Guide)

```
┌─────────────┐    ┌─────────────┐    ┌─────────────┐
│   User A    │    │   User B    │    │   User C    │
└──────┬──────┘    └──────┬──────┘    └──────┬──────┘
       │                  │                  │
       ▼                  ▼                  ▼
┌─────────────┐    ┌─────────────┐    ┌─────────────┐
│ Canister A  │    │ Canister B  │    │ Canister C  │
│  (for A)    │    │  (for B)    │    │  (for C)    │
└─────────────┘    └─────────────┘    └─────────────┘
```

**Pros:**
- Complete isolation
- Independent upgrades
- Can hold user funds
- Unlimited per-user storage

**Cons:**
- Higher deployment cost
- More canisters to manage
- Complex orchestration

### Multi-Tenant Pattern (This Guide)

```
┌─────────────┐    ┌─────────────┐    ┌─────────────┐
│   User A    │    │   User B    │    │   User C    │
└──────┬──────┘    └──────┬──────┘    └──────┬──────┘
       │                  │                  │
       └──────────────────┼──────────────────┘
                          ▼
                   ┌─────────────┐
                   │   Shared    │
                   │  Canister   │
                   │             │
                   │ ┌─────────┐ │
                   │ │ User A  │ │
                   │ │  Data   │ │
                   │ ├─────────┤ │
                   │ │ User B  │ │
                   │ │  Data   │ │
                   │ ├─────────┤ │
                   │ │ User C  │ │
                   │ │  Data   │ │
                   │ └─────────┘ │
                   └─────────────┘
```

**Pros:**
- Cost-effective (one canister)
- Simpler deployment
- Easier updates
- Shared resource pool

**Cons:**
- Shared storage limits
- Must implement segregation
- Noisy neighbor risks
- Careful access control needed

---

## Architecture

### Layered Architecture

```
┌───────────────────────────────────────────────────────────┐
│                    MCP HTTP Layer                         │
│              (Authentication & Routing)                    │
└─────────────────────────┬─────────────────────────────────┘
                          │
┌─────────────────────────▼─────────────────────────────────┐
│                 Authorization Layer                        │
│          (Principal Extraction & Validation)               │
└─────────────────────────┬─────────────────────────────────┘
                          │
┌─────────────────────────▼─────────────────────────────────┐
│                   Tool Handler Layer                       │
│     (Business Logic with Principal Context)                │
└─────────────────────────┬─────────────────────────────────┘
                          │
┌─────────────────────────▼─────────────────────────────────┐
│                  Data Access Layer                         │
│           (Principal-Scoped Storage)                       │
│                                                            │
│  ┌──────────────────────────────────────────────────┐    │
│  │  Stable Storage (Indexed by Principal)           │    │
│  │                                                   │    │
│  │  principal_1 → { data, settings, state }        │    │
│  │  principal_2 → { data, settings, state }        │    │
│  │  principal_3 → { data, settings, state }        │    │
│  └──────────────────────────────────────────────────┘    │
└───────────────────────────────────────────────────────────┘
```

---

## Key Components

### 1. Principal-Based Storage

The foundation of multi-tenancy is storing all data keyed by principal:

```motoko
import Map "mo:map/Map";
import Principal "mo:base/Principal";

actor MultiTenantMCP {
  // Stable storage indexed by principal
  stable var userData = Map.new<Principal, UserData>();
  
  type UserData = {
    settings: Settings;
    items: [Item];
    createdAt: Time.Time;
    lastAccessed: Time.Time;
  };
};
```

### 2. Tenant Context

Every operation needs tenant context:

```motoko
module TenantContext {
  public type TenantContext = {
    principal: Principal;
    scopes: [Text];
    quotas: Quotas;
    metadata: ?Metadata;
  };
  
  public type Quotas = {
    maxItems: Nat;
    maxStorageBytes: Nat;
    requestsPerMinute: Nat;
  };
};
```

### 3. Access Control Layer

Enforce data isolation at every operation:

```motoko
module AccessControl {
  public func getTenantData(
    store: Map.Map<Principal, UserData>,
    tenant: Principal
  ) : ?UserData {
    Map.get(store, tenant)
  };
  
  public func setTenantData(
    store: Map.Map<Principal, UserData>,
    tenant: Principal,
    data: UserData
  ) : () {
    Map.set(store, tenant, data)
  };
  
  // CRITICAL: Never allow cross-tenant access
  public func validateAccess(
    requestedPrincipal: Principal,
    authenticatedPrincipal: Principal
  ) : Result.Result<(), Text> {
    if (Principal.equal(requestedPrincipal, authenticatedPrincipal)) {
      #ok()
    } else {
      #err("Access denied: Cannot access another tenant's data")
    }
  };
};
```

---

## Data Segregation Strategies

### Strategy 1: Map-Based Segregation (Recommended)

Store all tenant data in maps keyed by principal:

```motoko
import Map "mo:map/Map";
import { phash } "mo:map/Map";

actor {
  // Separate maps for different data types
  stable var userSettings = Map.new<Principal, Settings>();
  stable var userTasks = Map.new<Principal, [Task]>();
  stable var userNotes = Map.new<Principal, [Note]>();
  
  // Helper to ensure principal-based access
  private func getUserTasks(caller: Principal) : [Task] {
    switch (Map.get(userTasks, phash, caller)) {
      case (?tasks) tasks;
      case (null) [];
    }
  };
  
  private func setUserTasks(caller: Principal, tasks: [Task]) {
    Map.set(userTasks, phash, caller, tasks);
  };
};
```

### Strategy 2: Nested Data Structures

Use a top-level tenant record:

```motoko
type TenantRecord = {
  principal: Principal;
  settings: Settings;
  data: TenantData;
  metadata: Metadata;
};

type TenantData = {
  tasks: [Task];
  notes: [Note];
  tags: [Tag];
};

stable var tenants = Map.new<Principal, TenantRecord>();
```

### Strategy 3: Partitioned Storage

For large datasets, partition by principal hash:

```motoko
// Partition storage into buckets
stable var dataBuckets : [[var (Principal, UserData)]] = 
  Array.init(256, [var]);

private func getBucketIndex(p: Principal) : Nat {
  let hash = Principal.hash(p);
  hash % 256
};

public func getTenantData(caller: Principal) : ?UserData {
  let bucket = dataBuckets[getBucketIndex(caller)];
  for ((principal, data) in bucket.vals()) {
    if (Principal.equal(principal, caller)) {
      return ?data;
    };
  };
  null
};
```

---

## Step-by-Step Implementation

### Step 1: Define Your Data Model

```motoko
// src/Types.mo
module Types {
  public type TenantId = Principal;
  
  public type UserSettings = {
    displayName: ?Text;
    theme: Text;
    notifications: Bool;
    timezone: Text;
  };
  
  public type Task = {
    id: Text;
    title: Text;
    completed: Bool;
    createdAt: Time.Time;
    dueDate: ?Time.Time;
  };
  
  public type TenantData = {
    settings: UserSettings;
    tasks: [Task];
    createdAt: Time.Time;
    lastModified: Time.Time;
    storageUsed: Nat; // bytes
  };
  
  public type Quotas = {
    maxTasks: Nat;
    maxStorageBytes: Nat;
    requestsPerHour: Nat;
  };
};
```

### Step 2: Create Storage Module

```motoko
// src/Storage.mo
import Map "mo:map/Map";
import { phash } "mo:map/Map";
import Principal "mo:base/Principal";
import Time "mo:base/Time";
import Result "mo:base/Result";

import Types "Types";

module Storage {
  public type Store = {
    tenants: Map.Map<Principal, Types.TenantData>;
    quotas: Map.Map<Principal, Types.Quotas>;
  };
  
  public func init() : Store {
    {
      tenants = Map.new<Principal, Types.TenantData>();
      quotas = Map.new<Principal, Types.Quotas>();
    }
  };
  
  public func getTenant(
    store: Store,
    principal: Principal
  ) : ?Types.TenantData {
    Map.get(store.tenants, phash, principal)
  };
  
  public func getOrCreateTenant(
    store: Store,
    principal: Principal
  ) : Types.TenantData {
    switch (Map.get(store.tenants, phash, principal)) {
      case (?data) data;
      case (null) {
        let newTenant: Types.TenantData = {
          settings = {
            displayName = null;
            theme = "light";
            notifications = true;
            timezone = "UTC";
          };
          tasks = [];
          createdAt = Time.now();
          lastModified = Time.now();
          storageUsed = 0;
        };
        Map.set(store.tenants, phash, principal, newTenant);
        newTenant
      };
    }
  };
  
  public func updateTenant(
    store: Store,
    principal: Principal,
    data: Types.TenantData
  ) : () {
    Map.set(store.tenants, phash, principal, data);
  };
  
  public func deleteTenant(
    store: Store,
    principal: Principal
  ) : Bool {
    switch (Map.remove(store.tenants, phash, principal)) {
      case (?_) true;
      case (null) false;
    }
  };
  
  public func getTenantCount(store: Store) : Nat {
    Map.size(store.tenants)
  };
  
  public func getQuota(
    store: Store,
    principal: Principal
  ) : Types.Quotas {
    switch (Map.get(store.quotas, phash, principal)) {
      case (?quota) quota;
      case (null) {
        // Default quotas
        {
          maxTasks = 1000;
          maxStorageBytes = 10_000_000; // 10 MB
          requestsPerHour = 1000;
        }
      };
    }
  };
};
```

### Step 3: Implement Access Control

```motoko
// src/AccessControl.mo
import Principal "mo:base/Principal";
import Result "mo:base/Result";
import Array "mo:base/Array";

import Types "Types";
import Storage "Storage";

module AccessControl {
  public type AccessError = {
    #Unauthorized;
    #QuotaExceeded: Text;
    #InvalidOperation: Text;
  };
  
  // Verify caller owns the data
  public func validateTenantAccess(
    caller: Principal,
    targetPrincipal: Principal
  ) : Result.Result<(), AccessError> {
    if (Principal.equal(caller, targetPrincipal)) {
      #ok()
    } else {
      #err(#Unauthorized)
    }
  };
  
  // Check if operation would exceed quota
  public func checkQuota(
    store: Storage.Store,
    tenant: Principal,
    operation: {
      #AddTask;
      #AddStorage: Nat;
    }
  ) : Result.Result<(), AccessError> {
    let quota = Storage.getQuota(store, tenant);
    let data = Storage.getTenant(store, tenant);
    
    switch (data) {
      case (null) #ok(); // New tenant, allow
      case (?tenantData) {
        switch (operation) {
          case (#AddTask) {
            if (tenantData.tasks.size() >= quota.maxTasks) {
              #err(#QuotaExceeded("Maximum tasks reached"))
            } else {
              #ok()
            }
          };
          case (#AddStorage(bytes)) {
            if (tenantData.storageUsed + bytes > quota.maxStorageBytes) {
              #err(#QuotaExceeded("Storage limit exceeded"))
            } else {
              #ok()
            }
          };
        }
      };
    }
  };
  
  // Rate limiting per tenant
  public type RateLimiter = {
    requests: Map.Map<Principal, [(Time.Time, Nat)]>;
  };
  
  public func checkRateLimit(
    limiter: RateLimiter,
    tenant: Principal,
    quota: Types.Quotas
  ) : Result.Result<(), AccessError> {
    let now = Time.now();
    let oneHourAgo = now - (60 * 60 * 1_000_000_000);
    
    // Get recent requests
    switch (Map.get(limiter.requests, phash, tenant)) {
      case (null) {
        // First request
        Map.set(limiter.requests, phash, tenant, [(now, 1)]);
        #ok()
      };
      case (?history) {
        // Filter to last hour and count
        let recentRequests = Array.filter<(Time.Time, Nat)>(
          history,
          func((timestamp, _)) { timestamp > oneHourAgo }
        );
        
        let totalRequests = Array.foldLeft<(Time.Time, Nat), Nat>(
          recentRequests,
          0,
          func(sum, (_, count)) { sum + count }
        );
        
        if (totalRequests >= quota.requestsPerHour) {
          #err(#QuotaExceeded("Rate limit exceeded"))
        } else {
          // Add current request
          let updated = Array.append(recentRequests, [(now, 1)]);
          Map.set(limiter.requests, phash, tenant, updated);
          #ok()
        }
      };
    }
  };
};
```

### Step 4: Create Tool Handlers with Tenant Context

```motoko
// src/tools/task_create.mo
import McpTypes "mo:mcp-motoko-sdk/mcp/Types";
import AuthTypes "mo:mcp-motoko-sdk/auth/Types";
import Result "mo:base/Result";
import Principal "mo:base/Principal";
import Time "mo:base/Time";
import Json "mo:json";
import Array "mo:base/Array";

import Types "../Types";
import Storage "../Storage";
import AccessControl "../AccessControl";

module {
  public type Context = {
    store: Storage.Store;
    rateLimiter: AccessControl.RateLimiter;
  };
  
  public func config() : McpTypes.Tool = {
    name = "task_create";
    title = ?"Create Task";
    description = ?(
      "Creates a new task in your personal task list. " #
      "Each user has their own isolated task list."
    );
    payment = null;
    inputSchema = Json.obj([
      ("type", Json.str("object")),
      ("properties", Json.obj([
        ("title", Json.obj([
          ("type", Json.str("string")),
          ("description", Json.str("Task title"))
        ])),
        ("dueDate", Json.obj([
          ("type", Json.str("string")),
          ("description", Json.str("Optional due date (ISO 8601)"))
        ]))
      ])),
      ("required", Json.arr([Json.str("title")]))
    ]);
    outputSchema = ?Json.obj([
      ("type", Json.str("object")),
      ("properties", Json.obj([
        ("id", Json.obj([("type", Json.str("string"))])),
        ("title", Json.obj([("type", Json.str("string"))])),
        ("createdAt", Json.obj([("type", Json.str("string"))]))
      ]))
    ]);
  };
  
  public func handle(context: Context) : (
    McpTypes.JsonValue,
    ?AuthTypes.AuthInfo,
    (Result.Result<McpTypes.CallToolResult, McpTypes.HandlerError>) -> ()
  ) -> async () {
    
    func(args, auth, cb) : async () {
      func makeError(message: Text) {
        cb(#ok({
          content = [#text({ text = message })];
          isError = true;
          structuredContent = null;
        }));
      };
      
      func ok(structured: Json.Json) {
        cb(#ok({
          content = [#text({ text = Json.stringify(structured, null) })];
          isError = false;
          structuredContent = ?structured;
        }));
      };
      
      // STEP 1: Extract tenant principal from auth
      let tenantPrincipal = switch (auth) {
        case (?authInfo) authInfo.principal;
        case (null) {
          return makeError("Authentication required");
        };
      };
      
      // STEP 2: Rate limiting
      let quota = Storage.getQuota(context.store, tenantPrincipal);
      switch (AccessControl.checkRateLimit(
        context.rateLimiter,
        tenantPrincipal,
        quota
      )) {
        case (#err(#QuotaExceeded(msg))) {
          return makeError(msg);
        };
        case (#err(_)) {
          return makeError("Access denied");
        };
        case (#ok()) {};
      };
      
      // STEP 3: Check quota
      switch (AccessControl.checkQuota(
        context.store,
        tenantPrincipal,
        #AddTask
      )) {
        case (#err(#QuotaExceeded(msg))) {
          return makeError(msg);
        };
        case (#err(_)) {
          return makeError("Quota check failed");
        };
        case (#ok()) {};
      };
      
      // STEP 4: Parse inputs
      let title = switch (Json.getAsText(args, "title")) {
        case (#ok(t)) t;
        case (_) {
          return makeError("Missing 'title'");
        };
      };
      
      // STEP 5: Get or create tenant data
      var tenantData = Storage.getOrCreateTenant(
        context.store,
        tenantPrincipal
      );
      
      // STEP 6: Create task
      let taskId = Principal.toText(tenantPrincipal) # "-" # 
                   Int.toText(Time.now());
      
      let newTask: Types.Task = {
        id = taskId;
        title = title;
        completed = false;
        createdAt = Time.now();
        dueDate = null; // Could parse from args
      };
      
      // STEP 7: Update tenant data
      let updatedTasks = Array.append(tenantData.tasks, [newTask]);
      tenantData := {
        tenantData with
        tasks = updatedTasks;
        lastModified = Time.now();
      };
      
      Storage.updateTenant(context.store, tenantPrincipal, tenantData);
      
      // STEP 8: Return success
      let output = Json.obj([
        ("id", Json.str(newTask.id)),
        ("title", Json.str(newTask.title)),
        ("createdAt", Json.str(Int.toText(newTask.createdAt)))
      ]);
      
      ok(output);
    };
  };
};
```

### Step 5: Main Actor with Multi-Tenant Support

```motoko
// src/main.mo
import Result "mo:base/Result";
import Principal "mo:base/Principal";
import Map "mo:map/Map";

import Mcp "mo:mcp-motoko-sdk/mcp/Mcp";
import McpTypes "mo:mcp-motoko-sdk/mcp/Types";
import HttpHandler "mo:mcp-motoko-sdk/mcp/HttpHandler";
import AuthState "mo:mcp-motoko-sdk/auth/State";
import AuthTypes "mo:mcp-motoko-sdk/auth/Types";

import Types "Types";
import Storage "Storage";
import AccessControl "AccessControl";
import TaskCreate "tools/task_create";
import TaskList "tools/task_list";

shared ({ caller = deployer }) actor class MultiTenantMCP() = self {
  
  // Admin/owner for canister management
  var owner: Principal = deployer;
  
  // Multi-tenant storage
  var store: Storage.Store = Storage.init();
  
  // Rate limiting
  var rateLimiter: AccessControl.RateLimiter = {
    requests = Map.new<Principal, [(Time.Time, Nat)]>();
  };
  
  // Authentication context
  let issuerUrl = "https://your-issuer.icp0.io";
  let requiredScopes = ["openid"];
  
  transient let authContext: ?AuthTypes.AuthContext = ?AuthState.init(
    Principal.fromActor(self),
    owner,
    issuerUrl,
    requiredScopes,
    transformJwksResponse,
  );
  
  // Tool context (shared across all tenants)
  transient let toolContext = {
    store = store;
    rateLimiter = rateLimiter;
  };
  
  // Register tools
  transient let tools: [McpTypes.Tool] = [
    TaskCreate.config(),
    TaskList.config(),
  ];
  
  // MCP configuration
  transient let mcpConfig: McpTypes.McpConfig = {
    self = Principal.fromActor(self);
    allowanceUrl = null;
    serverInfo = {
      name = "io.example.task-manager";
      title = "Multi-Tenant Task Manager";
      version = "1.0.0";
    };
    resources = [];
    resourceReader = func(uri) { null };
    tools = tools;
    toolImplementations = [
      ("task_create", TaskCreate.handle(toolContext)),
      ("task_list", TaskList.handle(toolContext)),
    ];
    beacon = null;
  };
  
  transient let mcpServer = Mcp.createServer(mcpConfig);
  
  // HTTP handlers
  public query func http_request(
    req: HttpTypes.HttpRequest
  ) : async HttpTypes.HttpResponse {
    let ctx = {
      self = Principal.fromActor(self);
      active_streams = Map.new();
      mcp_server = mcpServer;
      streaming_callback = http_request_streaming_callback;
      auth = authContext;
      http_asset_cache = null;
      mcp_path = ?"/mcp";
    };
    
    switch (HttpHandler.http_request(ctx, req)) {
      case (?response) response;
      case (null) {
        // Handle custom routes
        {
          status_code = 404;
          headers = [];
          body = Blob.fromArray([]);
          upgrade = null;
          streaming_strategy = null;
        }
      };
    }
  };
  
  public shared func http_request_update(
    req: HttpTypes.HttpRequest
  ) : async HttpTypes.HttpResponse {
    let ctx = {
      self = Principal.fromActor(self);
      active_streams = Map.new();
      mcp_server = mcpServer;
      streaming_callback = http_request_streaming_callback;
      auth = authContext;
      http_asset_cache = null;
      mcp_path = ?"/mcp";
    };
    
    switch (await HttpHandler.http_request_update(ctx, req)) {
      case (?response) response;
      case (null) {
        {
          status_code = 404;
          headers = [];
          body = Blob.fromArray([]);
          upgrade = null;
          streaming_strategy = null;
        }
      };
    }
  };
  
  // Admin functions
  public query func get_owner() : async Principal { owner };
  
  public shared ({ caller }) func set_owner(
    newOwner: Principal
  ) : async Result.Result<(), Text> {
    if (caller != owner) {
      return #err("Only owner can set new owner");
    };
    owner := newOwner;
    #ok()
  };
  
  // Tenant management (admin only)
  public query ({ caller }) func get_tenant_count() : async Nat {
    if (caller != owner) {
      return 0;
    };
    Storage.getTenantCount(store)
  };
  
  public query ({ caller }) func get_tenant_data(
    tenant: Principal
  ) : async ?Types.TenantData {
    // Allow admin to view any tenant, or tenant to view themselves
    if (caller != owner and not Principal.equal(caller, tenant)) {
      return null;
    };
    Storage.getTenant(store, tenant)
  };
  
  // Allow users to delete their own data (GDPR compliance)
  public shared ({ caller }) func delete_my_data() : async Bool {
    Storage.deleteTenant(store, caller)
  };
};
```

---

## Authentication & Authorization

### Principal-Based Authentication

Every request must identify the tenant:

```motoko
// Extract principal from authentication
let tenantPrincipal = switch (auth) {
  case (?authInfo) authInfo.principal;
  case (null) {
    return makeError("Authentication required");
  };
};

// All subsequent operations use this principal
let tenantData = Storage.getTenant(store, tenantPrincipal);
```

### Scope-Based Permissions

Use OAuth scopes for fine-grained control:

```motoko
public func checkScope(
  auth: ?AuthTypes.AuthInfo,
  requiredScope: Text
) : Result.Result<(), Text> {
  switch (auth) {
    case (?authInfo) {
      if (Array.contains(requiredScope, authInfo.scopes, Text.equal)) {
        #ok()
      } else {
        #err("Missing required scope: " # requiredScope)
      }
    };
    case (null) {
      #err("Authentication required")
    };
  }
};

// In tool handler
switch (checkScope(auth, "write:tasks")) {
  case (#err(msg)) { return makeError(msg) };
  case (#ok()) {};
};
```

### Admin vs Tenant Operations

```motoko
public type OperationType = {
  #TenantOperation: Principal;  // Normal user operation
  #AdminOperation;              // Canister owner operation
};

public func authorizeOperation(
  caller: Principal,
  owner: Principal,
  operation: OperationType
) : Result.Result<(), Text> {
  switch (operation) {
    case (#TenantOperation(tenant)) {
      // Tenant can only access their own data
      if (Principal.equal(caller, tenant)) {
        #ok()
      } else {
        #err("Cannot access another tenant's data")
      }
    };
    case (#AdminOperation) {
      // Only owner can perform admin operations
      if (Principal.equal(caller, owner)) {
        #ok()
      } else {
        #err("Admin access required")
      }
    };
  }
};
```

---

## Storage Patterns

### Pattern 1: Lazy Initialization

Create tenant records on first access:

```motoko
public func getOrCreateTenant(
  store: Store,
  principal: Principal
) : TenantData {
  switch (Map.get(store.tenants, phash, principal)) {
    case (?data) data;
    case (null) {
      let newTenant = createDefaultTenant(principal);
      Map.set(store.tenants, phash, principal, newTenant);
      newTenant
    };
  }
};
```

### Pattern 2: Batch Operations

Reduce upgrade overhead with batch updates:

```motoko
public type BatchUpdate = {
  tenant: Principal;
  operations: [Operation];
};

public type Operation = {
  #AddTask: Task;
  #UpdateTask: (Text, Task);
  #DeleteTask: Text;
};

public func applyBatchUpdate(
  store: Store,
  update: BatchUpdate
) : Result.Result<(), Text> {
  var tenantData = switch (Storage.getTenant(store, update.tenant)) {
    case (?data) data;
    case (null) { return #err("Tenant not found") };
  };
  
  for (op in update.operations.vals()) {
    switch (op) {
      case (#AddTask(task)) {
        tenantData := {
          tenantData with
          tasks = Array.append(tenantData.tasks, [task]);
        };
      };
      case (#UpdateTask(id, task)) {
        // Update logic
      };
      case (#DeleteTask(id)) {
        // Delete logic
      };
    };
  };
  
  Storage.updateTenant(store, update.tenant, tenantData);
  #ok()
};
```

### Pattern 3: Pagination for Large Datasets

```motoko
public type PaginationArgs = {
  offset: Nat;
  limit: Nat;
};

public type PaginatedResult<T> = {
  items: [T];
  total: Nat;
  hasMore: Bool;
};

public func getTasks(
  store: Store,
  tenant: Principal,
  pagination: PaginationArgs
) : PaginatedResult<Task> {
  let tenantData = switch (Storage.getTenant(store, tenant)) {
    case (?data) data;
    case (null) {
      return {
        items = [];
        total = 0;
        hasMore = false;
      };
    };
  };
  
  let total = tenantData.tasks.size();
  let startIndex = Nat.min(pagination.offset, total);
  let endIndex = Nat.min(startIndex + pagination.limit, total);
  
  let items = Array.subArray(
    tenantData.tasks,
    startIndex,
    endIndex - startIndex
  );
  
  {
    items = items;
    total = total;
    hasMore = endIndex < total;
  }
};
```

---

## Security Considerations

### 1. Always Validate Principal

```motoko
// ❌ NEVER DO THIS - allows cross-tenant access
public func getTask(taskId: Text) : ?Task {
  // Searches across ALL tenants - DANGEROUS!
  for ((principal, data) in store.tenants.entries()) {
    for (task in data.tasks.vals()) {
      if (task.id == taskId) {
        return ?task;
      };
    };
  };
  null
};

// ✅ ALWAYS DO THIS - scoped to tenant
public func getTask(
  tenant: Principal,
  taskId: Text
) : ?Task {
  let tenantData = switch (Storage.getTenant(store, tenant)) {
    case (?data) data;
    case (null) { return null };
  };
  
  Array.find<Task>(
    tenantData.tasks,
    func(t) { t.id == taskId }
  )
};
```

### 2. Prevent Data Leakage in Errors

```motoko
// ❌ BAD - leaks existence of other tenants
if (targetPrincipal != caller) {
  return #err("Cannot access data for principal: " # 
              Principal.toText(targetPrincipal));
};

// ✅ GOOD - generic error message
if (targetPrincipal != caller) {
  return #err("Access denied");
};
```

### 3. Audit Logging

```motoko
type AuditLog = {
  timestamp: Time.Time;
  tenant: Principal;
  operation: Text;
  success: Bool;
  details: ?Text;
};

var auditLogs = Buffer.Buffer<AuditLog>(0);

func logOperation(
  tenant: Principal,
  operation: Text,
  success: Bool,
  details: ?Text
) {
  auditLogs.add({
    timestamp = Time.now();
    tenant = tenant;
    operation = operation;
    success = success;
    details = details;
  });
  
  // Keep only last 10000 entries
  if (auditLogs.size() > 10000) {
    auditLogs.removeLast();
  };
};
```

### 4. Input Validation

```motoko
func validateTaskTitle(title: Text) : Result.Result<(), Text> {
  if (title.size() == 0) {
    return #err("Title cannot be empty");
  };
  if (title.size() > 500) {
    return #err("Title too long (max 500 characters)");
  };
  #ok()
};

func sanitizeInput(input: Text) : Text {
  // Remove control characters, normalize whitespace
  Text.trim(input, #text(" \t\n\r"))
};
```

---

## Scaling & Performance

### Memory Management

```motoko
// Monitor per-tenant storage
public query func get_storage_stats() : async {
  totalTenants: Nat;
  totalStorageBytes: Nat;
  avgStoragePerTenant: Nat;
} {
  var totalStorage: Nat = 0;
  let tenantCount = Storage.getTenantCount(store);
  
  for ((_, data) in store.tenants.entries()) {
    totalStorage += data.storageUsed;
  };
  
  {
    totalTenants = tenantCount;
    totalStorageBytes = totalStorage;
    avgStoragePerTenant = if (tenantCount > 0) {
      totalStorage / tenantCount
    } else {
      0
    };
  }
};
```

### Archiving Old Data

```motoko
// Move inactive tenants to archive
public shared ({ caller }) func archive_inactive_tenants(
  inactiveDays: Nat
) : async Nat {
  if (caller != owner) {
    return 0;
  };
  
  let now = Time.now();
  let cutoffTime = now - (inactiveDays * 24 * 60 * 60 * 1_000_000_000);
  var archivedCount: Nat = 0;
  
  for ((principal, data) in store.tenants.entries()) {
    if (data.lastModified < cutoffTime) {
      // Move to archive storage or export
      // ...
      Storage.deleteTenant(store, principal);
      archivedCount += 1;
    };
  };
  
  archivedCount
};
```

### Caching Frequently Accessed Data

```motoko
// Cache hot data
var recentAccessCache = Map.new<Principal, (TenantData, Time.Time)>();
let cacheExpiryNs: Int = 60_000_000_000; // 60 seconds

public func getCachedTenantData(
  tenant: Principal
) : ?TenantData {
  switch (Map.get(recentAccessCache, phash, tenant)) {
    case (?(data, cachedAt)) {
      if (Time.now() - cachedAt < cacheExpiryNs) {
        return ?data;
      } else {
        Map.delete(recentAccessCache, phash, tenant);
        null
      }
    };
    case (null) null;
  }
};
```

---

## Example: Multi-Tenant Task Manager

See the complete example in the previous sections. Here's a high-level overview:

### Tools Provided

1. **task_create** - Create a new task (tenant-scoped)
2. **task_list** - List all tasks (tenant-scoped, paginated)
3. **task_update** - Update a task (tenant-scoped)
4. **task_delete** - Delete a task (tenant-scoped)
5. **settings_get** - Get user settings (tenant-scoped)
6. **settings_update** - Update user settings (tenant-scoped)

### Usage Flow

```
1. User authenticates → Gets principal P1
2. User calls task_create → Data stored under P1
3. User calls task_list → Returns only P1's tasks
4. Different user (P2) calls task_list → Returns only P2's tasks
5. P1 cannot access P2's data (enforced by access control)
```

---

## Testing Multi-Tenancy

### Unit Tests

```motoko
// test/test_segregation.mo
import Debug "mo:base/Debug";
import Principal "mo:base/Principal";
import Storage "../src/Storage";

actor {
  public func run() : async () {
    let store = Storage.init();
    
    // Create two test tenants
    let tenant1 = Principal.fromText("aaaaa-aa");
    let tenant2 = Principal.fromText("aaaaa-ab");
    
    // Add data for tenant1
    var data1 = Storage.getOrCreateTenant(store, tenant1);
    data1 := {
      data1 with
      tasks = [{
        id = "task1";
        title = "Tenant 1 Task";
        completed = false;
        createdAt = 0;
        dueDate = null;
      }];
    };
    Storage.updateTenant(store, tenant1, data1);
    
    // Add data for tenant2
    var data2 = Storage.getOrCreateTenant(store, tenant2);
    data2 := {
      data2 with
      tasks = [{
        id = "task2";
        title = "Tenant 2 Task";
        completed = false;
        createdAt = 0;
        dueDate = null;
      }];
    };
    Storage.updateTenant(store, tenant2, data2);
    
    // Verify segregation
    let retrieved1 = Storage.getTenant(store, tenant1);
    let retrieved2 = Storage.getTenant(store, tenant2);
    
    switch (retrieved1, retrieved2) {
      case (?d1, ?d2) {
        assert(d1.tasks.size() == 1);
        assert(d2.tasks.size() == 1);
        assert(d1.tasks[0].id != d2.tasks[0].id);
        Debug.print("✓ Data segregation test passed");
      };
      case (_) {
        Debug.trap("Test failed: Could not retrieve tenant data");
      };
    };
  };
};
```

### Integration Tests

```bash
#!/bin/bash
# test_multi_tenant.sh

CANISTER_ID=$(dfx canister id multi_tenant_mcp)

# Create API keys for two different users
KEY1=$(dfx canister call $CANISTER_ID create_my_api_key '("User 1", vec {})')
KEY2=$(dfx canister call $CANISTER_ID create_my_api_key '("User 2", vec {})')

# User 1 creates a task
curl -X POST "http://localhost:4943/mcp?canister=$CANISTER_ID" \
  -H "x-api-key: $KEY1" \
  -H "Content-Type: application/json" \
  -d '{
    "method": "tools/call",
    "params": {
      "name": "task_create",
      "arguments": {
        "title": "User 1 Task"
      }
    }
  }'

# User 2 creates a task
curl -X POST "http://localhost:4943/mcp?canister=$CANISTER_ID" \
  -H "x-api-key: $KEY2" \
  -H "Content-Type: application/json" \
  -d '{
    "method": "tools/call",
    "params": {
      "name": "task_create",
      "arguments": {
        "title": "User 2 Task"
      }
    }
  }'

# User 1 lists tasks (should only see their own)
curl -X POST "http://localhost:4943/mcp?canister=$CANISTER_ID" \
  -H "x-api-key: $KEY1" \
  -H "Content-Type: application/json" \
  -d '{
    "method": "tools/call",
    "params": {
      "name": "task_list",
      "arguments": {}
    }
  }'

echo "✓ Multi-tenant test completed"
```

---

## Migration from Provisioned to Multi-Tenant

### When to Migrate

Consider migrating from provisioned to multi-tenant when:

- ✅ You have many small, similar-sized tenants
- ✅ Per-tenant resource usage is predictable
- ✅ Data isolation via access control is sufficient
- ✅ You want to reduce operational complexity
- ✅ Cost optimization is a priority

### Migration Strategy

```motoko
// Migration tool
public shared ({ caller }) func migrate_provisioned_to_multitenant(
  provisionedCanisterId: Principal
) : async Result.Result<(), Text> {
  if (caller != owner) {
    return #err("Only owner can migrate");
  };
  
  // 1. Export data from provisioned canister
  let provisioned = actor(Principal.toText(provisionedCanisterId)) : 
    ProvisionedInterface;
  
  let exportedData = await provisioned.export_data();
  
  // 2. Determine tenant principal
  let tenantPrincipal = await provisioned.get_owner();
  
  // 3. Import to multi-tenant storage
  let tenantData: TenantData = {
    settings = exportedData.settings;
    tasks = exportedData.tasks;
    createdAt = exportedData.createdAt;
    lastModified = Time.now();
    storageUsed = calculateStorageUsed(exportedData);
  };
  
  Storage.updateTenant(store, tenantPrincipal, tenantData);
  
  // 4. Verify migration
  switch (Storage.getTenant(store, tenantPrincipal)) {
    case (?data) {
      if (data.tasks.size() == exportedData.tasks.size()) {
        #ok()
      } else {
        #err("Migration verification failed")
      }
    };
    case (null) {
      #err("Migration failed: Data not found")
    };
  }
};
```

---

## Best Practices

### 1. Design for Isolation from Day One

```motoko
// Always require principal parameter
public func getData(tenant: Principal) : ?TenantData;

// Never use global state without tenant scope
// ❌ var globalCounter: Nat = 0;
// ✅ var tenantCounters = Map.new<Principal, Nat>();
```

### 2. Implement Quotas Early

```motoko
let defaultQuotas: Quotas = {
  maxTasks = 1000;
  maxStorageBytes = 10_000_000;
  requestsPerHour = 1000;
};

// Check before every write operation
switch (checkQuota(store, tenant, operation)) {
  case (#err(e)) { return #err(e) };
  case (#ok()) {};
};
```

### 3. Monitor Resource Usage

```motoko
public query ({ caller }) func get_canister_stats() : async {
  memory: Nat;
  cycles: Nat;
  tenantCount: Nat;
  totalRequests: Nat;
} {
  if (caller != owner) {
    Debug.trap("Admin only");
  };
  
  {
    memory = Prim.rts_memory_size();
    cycles = ExperimentalCycles.balance();
    tenantCount = Storage.getTenantCount(store);
    totalRequests = getTotalRequestCount();
  }
};
```

### 4. Provide Self-Service Data Management

```motoko
// GDPR compliance
public shared ({ caller }) func export_my_data() : async ?Blob {
  switch (Storage.getTenant(store, caller)) {
    case (?data) {
      let json = serializeTenantData(data);
      ?Text.encodeUtf8(Json.stringify(json, null))
    };
    case (null) null;
  }
};

public shared ({ caller }) func delete_my_data() : async Bool {
  Storage.deleteTenant(store, caller)
};
```

### 5. Use Typed Principals

```motoko
module TenantId {
  public type TenantId = Principal;
  
  public func fromPrincipal(p: Principal) : TenantId = p;
  
  public func toPrincipal(t: TenantId) : Principal = t;
  
  public func equal(t1: TenantId, t2: TenantId) : Bool {
    Principal.equal(t1, t2)
  };
  
  public func toText(t: TenantId) : Text {
    Principal.toText(t)
  };
};
```

---

## Comparison Table

| Feature | Multi-Tenant | Provisioned |
|---------|--------------|-------------|
| **Cost** | Low (one canister) | High (many canisters) |
| **Deployment** | Simple | Complex |
| **Isolation** | Logical | Physical |
| **Storage Limit** | Shared (~4GB) | Per-canister (~4GB) |
| **Upgrades** | All at once | Independent |
| **Token Custody** | Not recommended | Supported |
| **Noisy Neighbor** | Possible | Impossible |
| **Best For** | Many small tenants | Few large tenants |

---

## References

### Documentation
- [Internet Computer Data Structures](https://internetcomputer.org/docs/current/developer-docs/backend/motoko/data-structures)
- [Motoko Map Library](https://mops.one/map)
- [Principal Authentication](https://internetcomputer.org/docs/current/references/ic-interface-spec#principal)
- [Stable Memory](https://internetcomputer.org/docs/current/developer-docs/backend/motoko/upgrades)

### Security
- [GDPR Compliance on ICP](https://internetcomputer.org/docs/current/developer-docs/web-apps/application-frontends/data-privacy)
- [Access Control Patterns](https://internetcomputer.org/docs/current/developer-docs/backend/motoko/security-best-practices)
- [Rate Limiting Strategies](https://forum.dfinity.org/t/rate-limiting-in-canisters/12345)

### Related Patterns
- [Wrapper Pattern Guide](./WRAPPER_PATTERN_GUIDE.md) - For provisioned canisters
- [MCP Motoko SDK](https://github.com/prometheusprotocol/mcp-motoko-sdk)

---

## Community & Support

- **Prometheus Protocol Discord**: [Join](https://discord.gg/prometheusprotocol)
- **DFINITY Forum**: [forum.dfinity.org](https://forum.dfinity.org)
- **GitHub Issues**: Report issues or request features

---

## License

This guide is licensed under the MIT License.

---

## Contributing

We welcome contributions! Share your multi-tenant patterns and learnings:

1. Fork the repository
2. Add your example in `examples/multi-tenant/`
3. Update this guide with lessons learned
4. Submit a pull request

---

**Build Secure Multi-Tenant MCP Services! 🏢**

Questions? Join the Prometheus Protocol Discord or tag @prometheusprotocol on X (Twitter).
