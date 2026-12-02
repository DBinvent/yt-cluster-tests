// Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
//! apv - demo 2: a payment that needs two approvals - signon, etcd
//! and labac end to end, on the published crates, as commands the demo's screens run:
//!
//! ```text
//! apv serve   --db <url> --listen <host:port>     an etcd server of its own: logins are signon's accounts, approvals on
//!                                                 (the demo's is rppd's embedded one, feature `approvals`)
//! apv idp     --listen <host:port>                a mock identity provider: its keys, an ID token per person
//! apv setup   --db <url> --etcd <url>             the groups' rules, the queue's levels, its gate, the requester role
//! apv show    rules|all --db <url>                the mapping: the cast, the provider's groups to labac groups, levels
//! apv signin  <who> --db <url> --idp <url> --etcd <url>   one person's sign-in, step by step
//! apv as <who> put|vote|get|txn|delrange <key> [value] --etcd <url>   an etcd call as that person
//! apv desk [prompt] --etcd <url>                  a prompt of those calls, each person signed in once
//!                                                 (`<who> put|vote|txn|delrange ...`, `state <key>`)
//! apv consume --etcd <url>                        a consumer of the queue: each payment as it is released
//! ```
//!
//! Each `--x` may come from the environment instead, `APV_X` (`APV_DB`, `APV_ETCD`, `APV_IDP`,
//! `APV_LISTEN`): the demo's screens type the short commands.
//!
//! The people (their group at the identity provider): pat (requesters), ann and bob (approvers),
//! rae (reviewers), vic (officers), bea (board). Their address is `<who>@demo.example`.
use std::collections::BTreeMap;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use base64::Engine;
use etcd_client::{Client, ConnectOptions, EventType, Permission};
use tokio::io::{AsyncReadExt, AsyncWriteExt};

const PEOPLE: &[(&str, &str)] = &[
    ("pat", "requesters"), ("ann", "approvers"), ("bob", "approvers"), ("rae", "reviewers"), ("vic", "officers"), ("bea", "board"),
];
/// the demo's one password for every account - an etcd login is a name and a password
const PASSWORD: &str = "a long enough demo pass 2026";
const PEER_TOKEN: &str = "the demo cluster's shared secret";
const CLUSTER: &str = "a0a0a0a0-0000-4000-8000-00000000a0a0";
const AUDIENCE: &str = "ytdemo";
const QUEUE: &str = "pay";
/// a level on a queue and what it allows (signon's approval scale)
const SCALE: &[(i16, &str)] = &[(1, "view"), (2, "comment"), (3, "recommend"), (4, "approve"), (5, "veto"), (6, "override")];
const B: &str = "\x1b[1m";
const G: &str = "\x1b[32m";
const C: &str = "\x1b[36m";
const R: &str = "\x1b[31m";
const N: &str = "\x1b[0m";

fn email(who: &str) -> String {
    if who == "root" { "root@demo.example".into() } else { format!("{who}@demo.example") }
}
fn group_of(who: &str) -> &'static str {
    PEOPLE.iter().find(|(p, _)| *p == who).map(|(_, g)| *g).unwrap_or("")
}
fn arg(a: &[String], name: &str) -> Option<String> {
    a.iter().position(|x| x == name).and_then(|i| a.get(i + 1).cloned())
}
fn need(a: &[String], name: &str) -> String {
    let env = format!("APV_{}", name.trim_start_matches('-').to_uppercase());
    arg(a, name).or_else(|| std::env::var(&env).ok().filter(|v| !v.is_empty()))
        .unwrap_or_else(|| { eprintln!("apv: {name} or {env} is needed"); std::process::exit(2) })
}
fn now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
}
fn upto(level: i16) -> String {
    SCALE.iter().filter(|(l, _)| *l <= level).map(|(_, a)| *a).collect::<Vec<_>>().join(", ")
}

#[tokio::main]
async fn main() {
    let a: Vec<String> = std::env::args().collect();
    let r = match a.get(1).map(String::as_str) {
        Some("serve") => serve(&a).await,
        Some("idp") => idp(&a).await,
        Some("setup") => setup(&a).await,
        Some("show") => show(&a).await,
        Some("signin") => signin(&a).await,
        Some("as") => call(&a).await,
        Some("consume") => consume(&a).await,
        Some("desk") => desk(&a).await,
        _ => Err("usage: apv serve|idp|setup|show|signin|as|consume ... (src/main.rs says the rest)".to_string()),
    };
    if let Err(e) = r {
        eprintln!("apv: {e}");
        std::process::exit(1);
    }
}

async fn pool(a: &[String]) -> Result<sqlx::PgPool, String> {
    sqlx::postgres::PgPoolOptions::new().max_connections(3).connect(&need(a, "--db")).await.map_err(|e| e.to_string())
}

// ── the etcd server ──────────────────────────────────────────────────────────
async fn serve(a: &[String]) -> Result<(), String> {
    let mut c = etcds::cli::EtcdConfig::with_defaults();
    c.cluster = CLUSTER.to_string();
    c.listen_client_urls = need(a, "--listen");
    c.auth_db_url = need(a, "--db");
    c.peer_token = PEER_TOKEN.to_string();
    c.auth = true;
    let n = etcds::cluster::EtcdNode::init(c, slog::Logger::root(slog::Discard, slog::o!())).await.map_err(|e| format!("{e:?}"))?;
    // serve() starts the server in a task of its own and returns: held here until stopped
    n.serve().await.map_err(|e| format!("{e:?}"))?;
    println!("etcd serving on {} - logins: signon's accounts; approvals on", need(a, "--listen"));
    let _ = tokio::signal::ctrl_c().await;
    Ok(())
}

// ── the mock identity provider ───────────────────────────────────────────────
async fn idp(a: &[String]) -> Result<(), String> {
    use rsa::pkcs1::EncodeRsaPrivateKey;
    use rsa::traits::PublicKeyParts;
    let listen = need(a, "--listen");
    let issuer = format!("http://{listen}");
    let key = rsa::RsaPrivateKey::new(&mut rsa::rand_core::OsRng, 2048).map_err(|e| e.to_string())?;
    let pem = key.to_pkcs1_pem(rsa::pkcs8::LineEnding::LF).map_err(|e| e.to_string())?;
    let enc = jsonwebtoken::EncodingKey::from_rsa_pem(pem.as_bytes()).map_err(|e| e.to_string())?;
    let b64 = |b: Vec<u8>| base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(b);
    let jwks = serde_json::json!({ "keys": [{ "kty": "RSA", "kid": "ytdemo", "alg": "RS256", "use": "sig",
        "n": b64(key.n().to_bytes_be()), "e": b64(key.e().to_bytes_be()) }] }).to_string();
    let l = tokio::net::TcpListener::bind(&listen).await.map_err(|e| e.to_string())?;
    println!("identity provider on {issuer} - its keys at /jwks.json, an ID token at /token?user=<who>");
    loop {
        let (mut s, _) = l.accept().await.map_err(|e| e.to_string())?;
        let mut buf = vec![0u8; 4096];
        let n = s.read(&mut buf).await.unwrap_or(0);
        let req = String::from_utf8_lossy(&buf[..n]).to_string();
        let path = req.split_whitespace().nth(1).unwrap_or("/").to_string();
        let (status, body) = if path == "/jwks.json" {
            ("200 OK", jwks.clone())
        } else if let Some(who) = path.strip_prefix("/token?user=") {
            let g = group_of(who);
            if g.is_empty() {
                ("404 Not Found", "{\"error\": \"no such person\"}".to_string())
            } else {
                let claims = serde_json::json!({ "iss": issuer, "aud": AUDIENCE, "sub": who, "email": email(who), "name": who,
                    "groups": [g], "iat": now(), "exp": now() + 3600 });
                let mut h = jsonwebtoken::Header::new(jsonwebtoken::Algorithm::RS256);
                h.kid = Some("ytdemo".into());
                let t = jsonwebtoken::encode(&h, &claims, &enc).map_err(|e| e.to_string())?;
                println!("  {who}: an ID token, groups [{g}]");
                ("200 OK", serde_json::json!({ "id_token": t }).to_string())
            }
        } else {
            ("404 Not Found", "{}".to_string())
        };
        let _ = s.write_all(format!("HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}", body.len()).as_bytes()).await;
    }
}

/// a GET to the identity provider, the body back (plain HTTP on the loopback, as the demo runs it)
async fn get(url: &str) -> Result<String, String> {
    let rest = url.strip_prefix("http://").ok_or("an http:// url")?;
    let (host, path) = rest.split_once('/').map(|(h, p)| (h.to_string(), format!("/{p}"))).unwrap_or((rest.to_string(), "/".into()));
    let mut s = tokio::net::TcpStream::connect(&host).await.map_err(|e| format!("{host}: {e}"))?;
    s.write_all(format!("GET {path} HTTP/1.1\r\nHost: {host}\r\nConnection: close\r\n\r\n").as_bytes()).await.map_err(|e| e.to_string())?;
    let mut out = String::new();
    s.read_to_string(&mut out).await.map_err(|e| e.to_string())?;
    Ok(out.split_once("\r\n\r\n").map(|(_, b)| b.to_string()).unwrap_or_default())
}

// ── the rules, the levels, the gate ───────────────────────────────────────────
async fn setup(a: &[String]) -> Result<(), String> {
    use signon::labac::{add_entry, add_rule, put_resource, Entry, MatchKind, Resource, Rule};
    let p = pool(a).await?;
    let e = |x: anyhow::Error| x.to_string();
    // a setup run again starts over: its rules and the queue's entries, not twice
    for q in ["DELETE FROM labac_rules WHERE source = 'oidc' AND claim = 'groups'", "DELETE FROM labac_entries WHERE kind = 'queue'"] {
        sqlx::query(q).execute(&p).await.map_err(|x| x.to_string())?;
    }
    // the identity provider's groups, each to the labac group of the same name
    for g in ["requesters", "approvers", "reviewers", "officers", "board"] {
        add_rule(&p, &Rule { id: 0, source: "oidc".into(), claim: "groups".into(), kind: MatchKind::Name, pattern: g.into(),
            group: Some(g.into()), label_key: None, label_value: None, level: 0, ceiling: None, pg_role: None,
            level_name: None, level_value: None }).await.map_err(e)?;
    }
    // the queue a resource of the kind `queue`; each group's level on it - the board's on every queue
    put_resource(&p, &Resource { kind: "queue".into(), id: QUEUE.into(), ..Default::default() }).await.map_err(e)?;
    for (g, r, l) in [("reviewers", QUEUE, 3), ("approvers", QUEUE, 4), ("officers", QUEUE, 5), ("board", "*", 6)] {
        add_entry(&p, &Entry { kind: "queue".into(), resource: r.into(), group: g.into(), level: l, ..Default::default() }).await.map_err(e)?;
    }
    // root, and the role whose members may put a request: write on the queue's producer keys
    let root = account(&p, "root").await?;
    signon::api::add_role(&p, "root").await.map_err(e)?;
    signon::grant_role(&p, root, "root").await.map_err(e)?;
    signon::api::add_role(&p, "requester").await.map_err(e)?;
    let mut c = login(&need(a, "--etcd"), "root").await?;
    c.role_grant_permission("requester", Permission::write(format!("/q/{QUEUE}/p/")).with_prefix()).await.map_err(|x| x.to_string())?;
    c.put(format!("/approval/{QUEUE}"), r#"{"need": 2}"#, None).await.map_err(|x| x.to_string())?;
    println!("set up: 5 rules, the queue `{QUEUE}` gated (need 2), its levels, the requester role");
    Ok(())
}

async fn account(p: &sqlx::PgPool, who: &str) -> Result<uuid::Uuid, String> {
    if let Some(id) = signon::api::add_account(p, &email(who), PASSWORD).await.map_err(|e| e.to_string())? {
        return Ok(id);
    }
    sqlx::query_scalar::<_, uuid::Uuid>("SELECT id FROM users WHERE email = $1").bind(email(who)).fetch_one(p).await.map_err(|e| e.to_string())
}

async fn login(url: &str, who: &str) -> Result<Client, String> {
    Client::connect([url], Some(ConnectOptions::new().with_user(email(who), PASSWORD))).await.map_err(|e| e.to_string())
}

// ── the mapping, as the tables hold it ─────────────────────────────────────────
async fn show(a: &[String]) -> Result<(), String> {
    let all = a.get(2).map(String::as_str) == Some("all");
    let p = pool(a).await?;
    let e = |x: sqlx::Error| x.to_string();
    let entries: Vec<(String, String, String, i16)> = sqlx::query_as(
        "SELECT kind, resource_id, abac_group, level FROM labac_entries ORDER BY level").fetch_all(&p).await.map_err(e)?;
    let level = |g: &str| entries.iter().find(|x| x.2 == g).map(|x| x.3);
    if all {
        println!("{B}The cast{N}");
        println!("  {:<5} {:<20} {:<16} {}", "who", "provider's group", "level on pay", "can");
        for (w, g) in PEOPLE {
            let (l, can) = match level(g) {
                Some(l) => (format!("{l}{}", if *g == "board" { " (every queue)" } else { "" }), upto(l)),
                None => ("-".to_string(), "put a request (role requester)".to_string()),
            };
            println!("  {w:<5} {g:<20} {l:<16} {can}");
        }
        println!();
    }
    let rules: Vec<(String, String, String, String, Option<String>)> = sqlx::query_as(
        "SELECT source, claim, match_kind, pattern, abac_group FROM labac_rules ORDER BY id").fetch_all(&p).await.map_err(e)?;
    println!("{B}signon: the provider's groups -> labac groups{N}  (labac_rules)");
    for (src, c, k, pt, g) in &rules {
        println!("  {src} {c} {k} {pt:<11} -> {C}{}{N}", g.clone().unwrap_or_default());
    }
    println!("\n{B}labac: each group's level{N}  (labac_entries)");
    for (k, r, g, l) in &entries {
        println!("  {k} {r:<4} {g:<11} {B}{l}{N}  {}", if all { upto(*l) } else { SCALE[(*l - 1) as usize].1.to_string() });
    }
    if all {
        println!("\n{B}the scale{N}  (labac_actions, else the approval default)");
        println!("  {}", SCALE.iter().map(|(l, x)| format!("{l} {x}")).collect::<Vec<_>>().join(" | "));
        println!("  and one etcd permission: role {C}requester{N} may write /q/{QUEUE}/p/ - a request is a put, not a vote");
    } else {
        println!("\nthe queue `{QUEUE}`: a request waits for {B}2{N} approvals  (/approval/{QUEUE})");
    }
    Ok(())
}

// ── one person's sign-in, step by step ───────────────────────────────────────
async fn signin(a: &[String]) -> Result<(), String> {
    let who = a.get(2).cloned().ok_or("signin <who>")?;
    let idp = need(a, "--idp");
    let p = pool(a).await?;
    // 1. the identity provider: an ID token
    let body = get(&format!("{idp}/token?user={who}")).await?;
    let token = serde_json::from_str::<serde_json::Value>(&body).ok()
        .and_then(|v| v["id_token"].as_str().map(String::from)).ok_or(format!("no token from {idp}: {body}"))?;
    let payload = token.split('.').nth(1).and_then(|x| base64::engine::general_purpose::URL_SAFE_NO_PAD.decode(x).ok())
        .and_then(|b| serde_json::from_slice::<serde_json::Value>(&b).ok()).unwrap_or_default();
    println!("{B}{who}{N} signs in at the identity provider: an ID token, groups {C}{}{N}", payload["groups"]);
    // 2. signon: the token verified - its signature, issuer, audience, time
    let idc = signon::jwt::verify_id_token(&token, &format!("{idp}/jwks.json"), &idp, AUDIENCE, None).await.map_err(|e| e.to_string())?;
    println!("  signon: the token verified (signature, issuer, audience, time)");
    // 3. the account: made at this first sign-in, found the next time
    let id = account(&p, &who).await?;
    if who == "pat" {
        signon::grant_role(&p, id, "requester").await.map_err(|e| e.to_string())?;
    }
    println!("  account {} ({}){}", email(&who), &id.to_string()[..8], if who == "pat" { ", role requester" } else { "" });
    // 4. labac: the rules on the token's groups - the subject
    let s = signon::labac::remap(&p, id, &signon::labac::claims_of_oidc(&idc)).await.map_err(|e| e.to_string())?;
    let groups: Vec<String> = s.groups.iter().cloned().collect();
    println!("  labac: rule matched -> group {C}{}{N}", groups.join(", "));
    // 5. its level on the queue
    let lv: Option<i16> = sqlx::query_scalar("SELECT max(level) FROM labac_entries WHERE kind = 'queue' AND resource_id IN ($1, '*') AND abac_group = ANY($2)")
        .bind(QUEUE).bind(&groups).fetch_one(&p).await.map_err(|e| e.to_string())?;
    match lv {
        Some(l) => println!("  on queue `{QUEUE}`: level {B}{l}{N} - {}", upto(l)),
        None => println!("  on queue `{QUEUE}`: no level{}", if who == "pat" { " - it puts requests, by its role" } else { "" }),
    }
    // 6. etcd: the person logs in, as any etcd client
    let mut c = login(&need(a, "--etcd"), &who).await?;
    let _ = c.get("/", Some(etcd_client::GetOptions::new().with_count_only())).await;
    println!("  etcd: logged in as {}  {G}ready{N}", email(&who));
    Ok(())
}

// ── etcd calls as a person ────────────────────────────────────────────────────
fn why(e: &etcd_client::Error) -> String {
    match e {
        etcd_client::Error::GRpcStatus(s) => {
            let c = format!("{:?}", s.code());
            let w = match c.as_str() {
                "PermissionDenied" => "no level for that",
                "FailedPrecondition" => "not now - vetoed, or nothing to lift",
                "InvalidArgument" => "not allowed on the approval keys",
                "NotFound" => "nothing waits under that key",
                "AlreadyExists" => "a request waits under that key already",
                _ => "",
            };
            format!("{R}refused{N}: {w} ({c})")
        }
        other => format!("{R}error{N}: {other}"),
    }
}

/// a refused way around the count: a vote is one put, counted - not in a transaction, never deleted
fn shortcut(e: &etcd_client::Error) -> String {
    match e {
        etcd_client::Error::GRpcStatus(s) => format!("{R}refused{N}: a vote is one put, counted - no transaction, no delete, root included ({:?})", s.code()),
        other => format!("{R}error{N}: {other}"),
    }
}

async fn call(a: &[String]) -> Result<(), String> {
    let who = a.get(2).cloned().ok_or("as <who> ...")?;
    let op = a.get(3).cloned().ok_or("as <who> put|vote|get ...")?;
    let key = a.get(4).cloned().ok_or("a key")?;
    let mut c = login(&need(a, "--etcd"), &who).await?;
    act(&mut c, &who, &op, &key, a.get(5).cloned()).await
}

/// `apv desk [prompt]`: a prompt of etcd calls as people, each logged in first and its session kept -
/// as an etcd client keeps it: `login <who>...` signs each in to etcd with its signon account (the
/// Auth API: a name and a password, a session token back), and that person's commands use the token.
/// A command of someone not logged in is refused. signon allows 30 sign-ins an address in five
/// minutes, 10 an account: one sign-in a person, not one a command. A line: `login <who>...`,
/// `<who> put <key> <value...>`, `<who> vote <key> <approve|recommend|comment ...|veto|override>`,
/// `<who> txn <key>`, `<who> delrange <prefix>`, `state <key>` (as root, the operator - logged in too).
async fn desk(a: &[String]) -> Result<(), String> {
    use std::io::Write;
    use tokio::io::AsyncBufReadExt;
    let url = need(a, "--etcd");
    let prompt = format!("{B}{}{N} ", a.get(2).cloned().unwrap_or_else(|| "apv>".into()));
    let mut people: BTreeMap<String, Client> = BTreeMap::new();
    let mut lines = tokio::io::BufReader::new(tokio::io::stdin()).lines();
    loop {
        print!("{prompt}");
        let _ = std::io::stdout().flush();
        let Ok(Some(line)) = lines.next_line().await else { println!(); return Ok(()) };
        let w: Vec<&str> = line.split_whitespace().collect();
        if w.is_empty() { continue; }
        if w[0] == "login" {
            for who in &w[1..] {
                match login(&url, who).await {
                    Ok(c) => {
                        people.insert(who.to_string(), c);
                        println!("{who}: {G}logged in{N} to etcd as {} - signon's account; the session kept, {who}'s commands use it", email(who));
                    }
                    Err(e) => println!("{who}: {R}not logged in{N} - {e}"),
                }
            }
            continue;
        }
        let (who, rest) = if w[0] == "state" { ("root", &w[..]) } else { (w[0], &w[1..]) };
        let Some(c) = people.get_mut(who) else {
            println!("{who}: {R}not logged in{N} - `login {who}` first");
            continue;
        };
        let op = rest.first().copied().unwrap_or("");
        let key = rest.get(1).copied().unwrap_or("").to_string();
        let value = if rest.len() > 2 { Some(rest[2..].join(" ").trim_matches('\'').to_string()) } else { None };
        if op == "state" {
            state(c, &key).await;
        } else if let Err(e) = act(c, who, op, &key, value).await {
            println!("{e}");
        }
    }
}

async fn act(c: &mut Client, who: &str, op: &str, key: &str, value: Option<String>) -> Result<(), String> {
    let key = key.to_string();
    match op {
        "put" => {
            let v = value.clone().unwrap_or_default();
            match c.put(format!("/q/{QUEUE}/p/{key}"), v.clone(), None).await {
                Ok(_) => println!("{who}: request {key} put - '{v}'"),
                Err(e) => println!("{who}: {}", why(&e)),
            }
        }
        "vote" => {
            let v = value.clone().unwrap_or_else(|| "approve".into());
            match c.put(format!("/approval/{QUEUE}/{key}"), v.clone(), None).await {
                Ok(_) => println!("{who}: {G}{v}{N} on {key}"),
                Err(e) => println!("{who}: {v} on {key} - {}", why(&e)),
            }
        }
        "get" => state(c, &key).await,
        "txn" => {
            // a vote inside a transaction: refused, as a transaction could carry a vote past the count
            let t = etcd_client::Txn::new().and_then([etcd_client::TxnOp::put(format!("/approval/{QUEUE}/{key}"), "approve", None)]);
            match c.txn(t).await {
                Ok(_) => println!("{who}: a transaction on /approval/{QUEUE}/{key} - {R}let through{N}"),
                Err(e) => println!("{who}: a transaction on /approval/{QUEUE}/{key} - {}", shortcut(&e)),
            }
        }
        "delrange" => match c.delete(key.clone(), Some(etcd_client::DeleteOptions::new().with_prefix())).await {
            Ok(_) => println!("{who}: delete everything under {key} - {R}let through{N}"),
            Err(e) => println!("{who}: delete everything under {key} - {}", shortcut(&e)),
        },
        _ => return Err(format!("as <who> put|vote|get|txn|delrange, not {op}")),
    }
    Ok(())
}

/// a request's state, as the operator reads it: the count, who approved, recommended, vetoed
async fn state(c: &mut Client, key: &str) {
    let names = |v: &serde_json::Value| v.as_array().map(|x| x.iter().filter_map(|e| e.as_str())
        .map(|e| e.split('@').next().unwrap_or(e).to_string()).collect::<Vec<_>>()).unwrap_or_default();
    match c.get(format!("/approval/{QUEUE}/{key}"), None).await {
        Ok(r) => match r.kvs().first() {
            Some(kv) => {
                let s: serde_json::Value = serde_json::from_slice(kv.value()).unwrap_or_default();
                let ap = names(&s["approved"]);
                let rec = names(&s["recommended"]);
                let mut line = format!("{key}: {B}{} of {}{N} approved", ap.len(), s["need"]);
                if !ap.is_empty() { line += &format!(" ({})", ap.join(", ")); }
                if !rec.is_empty() { line += &format!(", recommended by {}", rec.join(", ")); }
                if let Some(v) = s["vetoed_by"].as_str() { line += &format!(", {R}vetoed by {}{N}", v.split('@').next().unwrap_or(v)); }
                println!("{line}");
            }
            None => println!("{key}: nothing waits - let through, or never put"),
        },
        Err(e) => println!("{}", why(&e)),
    }
}

// ── the queue's consumer ─────────────────────────────────────────────────────
async fn consume(a: &[String]) -> Result<(), String> {
    let mut c = login(&need(a, "--etcd"), "root").await?;
    let me = uuid::Uuid::new_v4();
    let mut s = c.watch(format!("/q/{QUEUE}/c/{me}"), None).await.map_err(|e| e.to_string())?;
    println!("the consumer of queue `{QUEUE}`: waiting for payments let through");
    let mut seen: BTreeMap<String, ()> = BTreeMap::new();
    loop {
        let Some(r) = s.message().await.map_err(|e| e.to_string())? else { tokio::time::sleep(Duration::from_millis(200)).await; continue };
        for ev in r.events() {
            if ev.event_type() == EventType::Put && let Some(kv) = ev.kv() {
                let k = String::from_utf8_lossy(kv.key()).to_string();
                if seen.insert(k.clone(), ()).is_some() { continue; }
                println!("{B}{G}released{N}: {}", String::from_utf8_lossy(kv.value()));
                let _ = c.delete(kv.key(), None).await;
            }
        }
    }
}
