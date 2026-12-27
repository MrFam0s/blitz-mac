// Called in WKContentWorld.defaultClient, top frame only. Arguments are passed
// as structured data. Never return page text, account details or cookies.
if (window !== window.top || location.origin !== "https://developer.apple.com") return {state: "blocked"};
const visible = el => {
    if (el.closest("[hidden],[aria-hidden=true]")) return false;
    const box = el.getBoundingClientRect();
    const css = getComputedStyle(el);
    return box.width > 0 && box.height > 0 && css.visibility === "visible" && css.display !== "none";
};
const all = (selector, root = document) => Array.from(root.querySelectorAll(selector)).filter(visible);
const norm = value => String(value || "").replace(/([a-z])([A-Z])/g, "$1 $2")
    .toLowerCase().replace(/[\s:*\-‐‑–_./()]+/g, " ").trim();
const title = element => norm(element.innerText || element.value || element.getAttribute("aria-label"));
const main = document.querySelector("main,[role=main]") || document.body;
if (!main || !document.body) return {state: "loading", issue:"page"};
const evidence = () => {
    const blocks = all("h1,h2,h3,h4,p,[role=status],[role=alert],.confirmation,.success,.case-number", main)
        .filter(el => !el.closest("form,textarea,[contenteditable=true]"));
    for (const el of blocks) {
        const text = el.innerText.replace(/\s+/g, " ").trim();
        if (!text || text.length > 600 || request.body.includes(text)) continue;
        const match = text.match(/(?:^|\s)(?:case (?:id|number)|fallnummer|vorgangsnummer|anfragenummer|bearbeitungsnummer)\s*(?:is|lautet|ist)?\s*[:#]?\s*([0-9]{6,20})\b/i);
        if (match && !request.body.includes(match[1])) return {state: "confirmed", caseId: match[1]};
        if (/^(?:your (?:message|request|inquiry) has been (?:successfully )?(?:sent|submitted|received)|we(?:’ve|'ve| have) received your (?:message|request|inquiry)|ihre (?:nachricht|anfrage) wurde (?:erfolgreich )?(?:gesendet|übermittelt|verschickt)|wir haben ihre (?:nachricht|anfrage) erhalten)[.!\s]/i.test(text + " ")) {
            return {state: "confirmed"};
        }
    }
    return null;
};
if (action === "receipt") {
    // A redirect, disappearing editor or an echoed question is not a receipt.
    if (!location.pathname.startsWith("/contact/") || all("textarea,[contenteditable=true]").length)
        return {state: "unknown"};
    return evidence() || {state: "unknown"};
}
if (location.href !== request.url || !["fill","check","send"].includes(action)) return {state: "blocked", issue:"page"};
if (all("input[type=password]").length ||
    all("iframe", main).some(frame => /^https:\/\/(idmsa|account)\.apple\.com\//i.test(frame.src)))
    return {state: "login"};
if (evidence()) return {state: "blocked", issue:"receipt"};
// Apple may put the selected topic in a separate section before <main>.
// Keep the exact URL and a visible topic heading, never rely on a path,
// a link in the navigation or arbitrary words in the message.
const content = selector => all(selector, document.body).filter(el =>
    !el.closest("nav,[role=navigation]") && (!el.closest("footer,[role=contentinfo]") || el.closest("form")));
const headings = content("h1,h2,h3,h4,[role=heading]").map(title);
const fields = content("input,textarea,select").filter(el =>
    !["hidden","button","submit","reset"].includes(el.type));
const labelText = el => {
    const direct = Array.from(el.childNodes).filter(node => node.nodeType === Node.TEXT_NODE)
        .map(node => node.textContent).join(" ").trim();
    return direct || el.innerText;
};
const labels = el => {
    const linked = (el.getAttribute("aria-labelledby") || "").trim().split(/\s+/).filter(Boolean)
        .map(id => document.getElementById(id)?.innerText);
    const explicit = [el.getAttribute("aria-label"), ...Array.from(el.labels || []).map(labelText),
                      ...linked, linked.join(" ")].map(norm).filter(Boolean);
    // Generic IDs and names on unrelated fields (in particular Related Apps)
    // must not take precedence over a label attached to another concept.
    if (explicit.length) return explicit;
    const adjacent = [el.previousElementSibling, el.nextElementSibling].filter(label =>
        label?.matches("span,p,label") && (!label.htmlFor || label.htmlFor === el.id) &&
        !label.querySelector("input,textarea,select") && el.parentElement.querySelectorAll("input,textarea,select").length === 1);
    const captions = adjacent.map(label => norm(label.innerText)).filter(Boolean);
    return captions.length ? captions : [el.placeholder, el.name, el.id].map(norm).filter(Boolean);
};
const matches = (el, names) => labels(el).some(s => names.includes(s));
const find = (names, options = fields) => options.filter(el => matches(el, names));
const canFill = el => !el.disabled && !el.readOnly && el.getAttribute("aria-disabled") !== "true";
const editable = fields.filter(canFill);
const menu = fields.filter(el => el.tagName === "SELECT" &&
    /^(request an expedited app review|beschleunigte app prüfung beantragen)$/.test(title(el.selectedOptions[0] || el)));
if (request.topic === "status" && !headings.some(s => ["status der app rezension","status der app prüfung","app review status","status of app review"].includes(s)))
    return {state: "loading", issue: "topic"};
if (request.topic === "expedite" && menu.length !== 1) return {state: "loading", issue: "topic"};
if (request.topic === "clarification" && !headings.some(s => s.includes("support for an app rejection or removal") || s.includes("support für die ablehnung")))
    return {state: "loading", issue: "topic"};

// Compare the Apple-provided identity locally. Never write into account fields.
const accounts = fields.filter(el => el.tagName === "INPUT" && el.value.includes("@") &&
    (!canFill(el) || matches(el, ["apple account","apple id","e mail","email","email address","e mail adresse"])));
if (accounts.length !== 1 || accounts[0].value.trim().toLowerCase() !== request.email.toLowerCase())
    return {state: accounts.length ? "account" : "loading", issue: "account"};
const organizations = find(["organization","organisation","team","team name","organization name"]);
if (organizations.length && (!request.team || organizations.length !== 1 ||
    !organizations[0].value.split(/[^A-Z0-9]+/).includes(request.team))) return {state: "account", issue: "account"};

const inputs = editable.filter(el => el.tagName === "INPUT" && ["text","tel","number","search"].includes(el.type) && el !== accounts[0]);
const names = find(["app name","name der app","application name","appname"], inputs);
const ids = find(["apple account der app","apple id der app","apple id of app","apple id of the app",
    "app apple id","app apple account","apple account of app","app id","adam id","app appleid","appid","apple id"], inputs);
const platforms = fields.filter(el => el.tagName === "SELECT" &&
    (matches(el, ["platform","plattform","select a platform"]) ||
     Array.from(el.options).some(o => ["iOS","macOS"].includes(o.text.trim()))));
const bodies = find(["message","nachricht","comments","kommentare","your message","ihre nachricht","details",
    "reason","reason for request","additional information"], editable).filter(el => el.tagName === "TEXTAREA");
const subjects = find(["betreff","subject"], inputs);
const [name] = names, [id] = ids, [platform] = platforms, [body] = bodies;
for (const [controls, issue] of [[names,"appName"],[ids,"appId"],[platforms,"platform"],[bodies,"message"],[subjects,"subject"]]) {
    if (controls.length > 1) return {state:"blocked", issue};
}
if (!name) return {state:"loading", issue:"appName"};
if (new Set([...names,...ids,...subjects]).size !== names.length + ids.length + subjects.length)
    return {state:"blocked", issue:"ambiguous"};
const set = (el, value) => {
    if (el.value === value) return true;
    const unset = el.value === "" || (el.tagName === "SELECT" &&
        /^(select|select a platform|auswählen|plattform auswählen)$/.test(title(el.selectedOptions[0] || el)));
    if (action !== "fill" || !unset || !canFill(el) || (el.maxLength >= 0 && el.maxLength < value.length)) return false;
    const proto = el.tagName === "SELECT" ? HTMLSelectElement.prototype :
        el.tagName === "TEXTAREA" ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
    Object.getOwnPropertyDescriptor(proto, "value").set.call(el, value);
    for (const type of ["input","change"]) el.dispatchEvent(new Event(type, {bubbles:true}));
    return el.value === value;
};
if (!set(name, request.name)) return {state:"blocked", issue:"appName"};

// Some Apple workflows first search an app. A similar name is never enough.
const identifiesApp = el => el.getAttribute("data-app-id") === request.appId ||
    el.getAttribute("data-adam-id") === request.appId ||
    (el.innerText || "").split(/\D+/).includes(request.appId);
const options = all('[role=option],.autocomplete-results li,.typeahead li', main).filter(el => el.tagName !== "OPTION");
if (options.length) {
    const exact = options.filter(el => identifiesApp(el) && el.innerText.includes(request.name));
    if (action !== "fill" || exact.length !== 1 || exact[0].closest("a,button,input,label") ||
        exact[0].querySelector("a,button,input,label") || name.dataset.blitzSelected) return {state:"blocked", issue:"ambiguous"};
    name.dataset.blitzSelected = "true";
    exact[0].click();
    return {state:"loading", issue:"appId"};
}
if (id && !set(id, request.appId)) return {state:"blocked", issue:"appId"};
if (!id && (request.topic === "status" ||
    ![name, ...all("[data-app-id],[data-adam-id]", main)].some(el => identifiesApp(el) &&
        (el === name || el.innerText.includes(request.name))))) return {state:"loading", issue:"appId"};
if (!platform) return {state:"loading", issue:"platform"};
const supported = Array.from(platform.options).filter(o => !o.disabled && o.text.trim() === request.platform);
if (!supported.length) return {state:"loading", issue:"platform"};
if (supported.length !== 1 || !set(platform, supported[0].value)) return {state:"blocked", issue:"platform"};
if (!body) return {state:"loading", issue:"message"};

const buttons = content("button,input[type=submit],[role=button]").filter(el =>
    ["nachricht senden","send message","send","senden","submit","absenden"].includes(title(el)));
if (buttons.length !== 1) return {state:buttons.length ? "blocked" : "loading", issue:"button"};
const button = buttons[0];
const form = button.form || button.closest("form");
if ([name,id,platform,body,...subjects,...accounts,...organizations].filter(Boolean).some(el => (el.form || el.closest("form")) !== form))
    return {state:"blocked", issue:"destination"};
const safeAction = path => {
    const url = new URL(path || location.href, document.baseURI);
    return url.origin === location.origin && url.pathname.startsWith("/contact/") && !url.username && !url.password;
};
if (button.type === "reset" || !safeAction(form?.getAttribute("action")) || !safeAction(button.getAttribute("formaction")) ||
    button.closest("a") || (form?.target && form.target !== "_self") || button.hasAttribute("formtarget"))
    return {state:"blocked", issue:"destination"};
const known = [name, id, platform, body, ...subjects, ...accounts, ...organizations, ...menu];
for (const el of editable) {
    if (known.includes(el) || (el.form || el.closest("form")) !== form) continue;
    if (el.required || (["radio","checkbox"].includes(el.type) ? el.checked : el.value !== "")) return {state:"blocked", issue:"extraField"};
}
if (subjects.length && !set(subjects[0], request.subject)) return {state:"blocked", issue:"subject"};
if (!set(body, request.body)) return {state:"blocked", issue:"message"};
if (!canFill(button) || all(":invalid,[aria-invalid=true],[contenteditable=true]", form || main).length)
    return {state:"loading", issue:"validation"};
if (!known.filter(Boolean).every(el => el.isConnected) || name.value !== request.name || (id && id.value !== request.appId) ||
    platform.selectedOptions[0]?.text.trim() !== request.platform || body.value !== request.body) return {state:"blocked", issue:"changed"};
if (action === "send") {
    if (window.__blitzContactClicked) return {state:"blocked"};
    window.__blitzContactClicked = true;
    button.click();
    return {state: "clicked"};
}
return {state: "ready"};
