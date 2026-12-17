// JSON-RPC method whitelist for public RPC gateway (supports single and batch payloads).
var ALLOWED_PREFIXES = ["eth_", "net_", "web3_"];
var MAX_BATCH_SIZE = 20;

// Block stateful server-side filters (memory DoS on 4C8G) and local wallet signing RPCs.
var DENIED_METHODS = {
    "eth_newFilter": true,
    "eth_newBlockFilter": true,
    "eth_newPendingTransactionFilter": true,
    "eth_getFilterChanges": true,
    "eth_getFilterLogs": true,
    "eth_uninstallFilter": true,
    "eth_accounts": true,
    "eth_coinbase": true,
    "eth_sign": true,
    "eth_signTransaction": true,
    "eth_sendTransaction": true
};

function isAllowedMethod(method) {
    if (typeof method !== "string" || DENIED_METHODS[method]) {
        return false;
    }
    for (var i = 0; i < ALLOWED_PREFIXES.length; i++) {
        if (method.indexOf(ALLOWED_PREFIXES[i]) === 0) {
            return true;
        }
    }
    return false;
}

function reject(r, status, msg) {
    r.headersOut["Content-Type"] = "application/json";
    r.return(status, JSON.stringify({
        jsonrpc: "2.0",
        id: null,
        error: { code: -32601, message: msg }
    }));
}

function filter(r) {
    if (r.method === "OPTIONS") {
        r.return(204);
        return;
    }
    if (r.method !== "POST") {
        reject(r, 405, "Method not allowed");
        return;
    }
    var body = r.requestText;
    if (!body) {
        reject(r, 400, "Empty JSON-RPC body");
        return;
    }
    var payload;
    try {
        payload = JSON.parse(body);
    } catch (e) {
        reject(r, 400, "Invalid JSON payload");
        return;
    }

    var items = Array.isArray(payload) ? payload : [payload];
    if (items.length === 0 || items.length > MAX_BATCH_SIZE) {
        reject(r, 400, "Invalid JSON-RPC batch size");
        return;
    }
    for (var i = 0; i < items.length; i++) {
        if (!items[i] || !isAllowedMethod(items[i].method)) {
            reject(r, 403, "JSON-RPC method forbidden on public gateway");
            return;
        }
    }
    r.internalRedirect("@rpc_upstream");
}

export default { filter };
