import { execFileSync } from "node:child_process";
// Trace the release in a private test package. A stale native address may
// still work after release, so checking only the OpenSSL result misses it.
import { cpSync, mkdirSync, readFileSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";

function trace(root, name, statement, event) {
    const file = join(root, "crypto", name + ".mojo");
    const source = readFileSync(file, "utf8");
    const parts = source.split(statement);
    if (parts.length !== 2) throw new Error("Missing or ambiguous lifetime hook " + statement);
    const indent = parts[0].slice(parts[0].lastIndexOf("\n") + 1);
    writeFileSync(file, parts[0] + 'print("owner ' + event + '")\n' + indent + statement + parts[1]);
}

export function traced(work, root) {
    const modules = join(work, "traced");
    const native = join(modules, "tsonic_native/node_mojo");
    mkdirSync(native, { recursive: true });
    cpSync(join(root, "src"), native, { recursive: true, dereference: true });
    symlinkSync(join(work, "modules/tsonic_runtime"), join(modules, "tsonic_runtime"), "dir");
    trace(native, "material", "self.release(self.address)", "key");
    trace(native, "keys", "var size = pending(bio)", "export");
    trace(native, "hash", "self.calls[].release(self.context)", "digest");
    trace(native, "functions", "signature.resize(Int(count), 0)", "sign");
    trace(native, "functions", "return result == 1", "verify");
    return modules;
}

export function releaseOrder(output) {
    const events = [...output.matchAll(/^owner (\w+)$/gm)].map(match => match[1]);
    const pair = "export export key";
    const exercise = pair + " sign digest verify digest";
    const expected = [exercise, pair, "key key key key", exercise, "key key", exercise, "key key"].join(" ");
    if (events.join(" ") !== expected) throw new Error("Unexpected releases " + events.join(" "));
    return output.replace(/^owner \w+\n/gm, "");
}

export function credentials(work) {
    execFileSync("openssl", ["req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1",
        "-nodes", "-days", "1", "-subj", "/CN=localhost", "-keyout", "peer.key", "-out", "peer.crt"],
        { cwd: work, timeout: 15000, stdio: "pipe" });
}
