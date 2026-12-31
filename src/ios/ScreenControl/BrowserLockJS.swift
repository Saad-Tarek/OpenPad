import Foundation

/// The page-side half of the browser lock: reads what a button is, and clicks it only if it is still that.
enum BrowserLockJS {
    enum Find {
        case selector(String)
        case point(x: Int, y: Int)

        var js: String {
            switch self {
            case .selector(let s): return "document.querySelector(\(literal(s)))"
            case .point(let x, let y): return "document.elementFromPoint(\(x), \(y))"
            }
        }
        var name: String {
            switch self {
            case .selector(let s): return s
            case .point(let x, let y): return "(\(x), \(y))"
            }
        }
    }

    /// A JSON string is a safe JavaScript literal.
    static func literal(_ string: String) -> String {
        String(data: (try? JSONSerialization.data(withJSONObject: [string])) ?? Data("[\"\"]".utf8), encoding: .utf8)!.dropFirst().dropLast().description
    }

    /// Fills a file field with a file, as if the owner had chosen it. `{attached, name, size}` or `{error}`.
    static func attach(selector: String, name: String, data: Data) -> String {
        let kind = name.lowercased().hasSuffix(".pdf") ? "application/pdf" : "application/octet-stream"
        return """
        (function() {
            var el;
            try { el = document.querySelector(\(literal(selector))); } catch (e) { return JSON.stringify({error: 'Bad selector'}); }
            if (!el || el.tagName !== 'INPUT' || (el.getAttribute('type') || '').toLowerCase() !== 'file') return JSON.stringify({error: 'That is not a file field. Use find_elements to find the input of type file.'});
            if (el.disabled) return JSON.stringify({error: 'The file field is disabled'});
            var text = window.atob('\(data.base64EncodedString())'), bytes = new Uint8Array(text.length);
            for (var i = 0; i < text.length; i++) bytes[i] = text.charCodeAt(i);
            var box = new DataTransfer();
            box.items.add(new File([bytes], \(literal(name)), {type: '\(kind)'}));
            el.files = box.files;
            el.dispatchEvent(new Event('input', {bubbles: true}));
            el.dispatchEvent(new Event('change', {bubbles: true}));
            if (!el.files.length) return JSON.stringify({error: 'The page did not take the file.'});
            return JSON.stringify({attached: true, name: el.files[0].name, size: el.files[0].size});
        })()
        """
    }

    /// `{lock: {...}}` for BrowserPolicy.Target, or `{error}`.
    static func inspect(_ find: Find) -> String {
        "(function() { \(prelude(find)) return JSON.stringify({lock: info}); })()"
    }

    /// Clicks only if the button and its form are exactly what was checked (and, if asked, approved).
    static func click(_ find: Find, digest: String) -> String {
        """
        (function() { \(prelude(find))
            if (info.digest !== \(literal(digest))) return JSON.stringify({error: \(literal(BrowserPolicy.changedMessage))});
            var bOpts = {bubbles: true, cancelable: true, view: window};
            var nbOpts = {bubbles: false, cancelable: true, view: window};
            el.dispatchEvent(new MouseEvent('mouseover', bOpts));
            el.dispatchEvent(new MouseEvent('mouseenter', nbOpts));
            el.dispatchEvent(new MouseEvent('mousemove', bOpts));
            el.dispatchEvent(new MouseEvent('mousedown', bOpts));
            el.dispatchEvent(new MouseEvent('mouseup', bOpts));
            el.click();
            el.dispatchEvent(new MouseEvent('mouseleave', nbOpts));
            el.dispatchEvent(new MouseEvent('mouseout', bOpts));
            return JSON.stringify({clicked: true, tag: el.tagName, text: (el.innerText || '').substring(0, 100)});
        })()
        """
    }

    private static func prelude(_ find: Find) -> String {
        """
        var el;
        try { el = \(find.js); } catch (e) { return JSON.stringify({error: 'Bad selector: ' + \(literal(find.name))}); }
        if (!el) return JSON.stringify({error: 'Element not found: ' + \(literal(find.name))});
        if (el.disabled) return JSON.stringify({error: 'Element is disabled', tag: el.tagName});
        var info = (function(el) {
            function clean(s) { return (s == null ? '' : '' + s).replace(/\\s+/g, ' ').trim(); }
            var t = (el.closest && el.closest('button,input[type=submit],input[type=image],input[type=button],input[type=reset],a,[role=button],summary,label')) || el;
            var form = t.form || (t.closest && t.closest('form')) || null;
            var type = (t.getAttribute('type') || '').toLowerCase();
            // A tick box or a choice, or the words beside one.
            var box = t.tagName === 'LABEL' ? (t.control || t.querySelector('input')) : t;
            var choice = !!box && box.tagName === 'INPUT' && ['checkbox', 'radio'].indexOf((box.getAttribute('type') || '').toLowerCase()) >= 0;
            // Only inside a form with its own send button: that button asks, and its card lists the tick.
            // A box on its own may act the moment it is marked, so its words still count.
            choice = choice && !!form && !!form.querySelector('button:not([type]),button[type=submit],input[type=submit],input[type=image]');
            var submits = !!form && ((t.tagName === 'BUTTON' && (type === '' || type === 'submit')) || (t.tagName === 'INPUT' && (type === 'submit' || type === 'image')));
            var method = clean(t.getAttribute('formmethod') || (form && form.getAttribute('method')) || 'get').toLowerCase();
            var img = t.querySelector && t.querySelector('img[alt]');
            var labels = [];
            [t.innerText, t.value, t.getAttribute('aria-label'), t.getAttribute('title'), img && img.alt].forEach(function(s) {
                s = clean(s).substring(0, 120);
                if (s && labels.indexOf(s) < 0) labels.push(s);
            });
            var all = (form || document).querySelectorAll('input,textarea,select');
            var fields = [], more = 0, fillable = 0, sensitive = false, sum = [];
            for (var i = 0; i < all.length; i++) {
                var e = all[i], k = (e.getAttribute('type') || '').toLowerCase();
                if (e.tagName === 'INPUT' && ['hidden', 'submit', 'button', 'image', 'reset'].indexOf(k) >= 0) continue;
                if (!(e.offsetWidth || e.offsetHeight || e.getClientRects().length)) continue;
                fillable++;
                if (e.tagName === 'TEXTAREA' || ['password', 'email', 'tel', 'file'].indexOf(k) >= 0) sensitive = true;
                var v;
                if (k === 'checkbox' || k === 'radio') v = e.checked ? 'yes' : '';
                else if (e.tagName === 'SELECT') v = clean(e.selectedOptions && e.selectedOptions[0] ? e.selectedOptions[0].text : '');
                else if (k === 'file') {
                    v = [];
                    for (var f = 0; e.files && f < e.files.length; f++) v.push(e.files[f].name + ' (' + Math.max(1, Math.round(e.files[f].size / 1024)) + ' KB)');
                    v = clean(v.join(', '));
                }
                else v = clean(e.value);
                sum.push((e.name || e.id || i) + '=' + (k === 'checkbox' || k === 'radio' ? e.value + ':' + e.checked : k === 'file' ? v : e.value));
                if (!v) continue;
                if (fields.length >= 12) { more++; continue; }
                var own = '';
                if (e.labels && e.labels[0]) {
                    // A label wrapped around its field also holds the field's own words (a dropdown's options).
                    var copy = e.labels[0].cloneNode(true), inner = copy.querySelectorAll('input,select,textarea,button');
                    for (var q = 0; q < inner.length; q++) inner[q].remove();
                    own = copy.textContent;
                }
                var l = clean(own || e.getAttribute('aria-label') || e.getAttribute('placeholder') || e.name || e.id || k || 'field');
                // One of a group of choices: show the group's question and the chosen answer.
                var group = (k === 'checkbox' || k === 'radio') && e.closest('fieldset');
                var legend = group && group.querySelector('legend');
                if (legend && clean(legend.textContent)) { v = l; l = clean(legend.textContent); }
                fields.push({l: l.substring(0, 60), v: k === 'password' ? '\\u2022\\u2022\\u2022\\u2022\\u2022\\u2022' : v.substring(0, 120)});
            }
            var text = [location.href, t.tagName, type, labels.join('/'), submits, method, form ? form.action : '', sum.join('&')].join('|');
            var h = 5381;
            for (var j = 0; j < text.length; j++) h = ((h * 33) ^ text.charCodeAt(j)) >>> 0;
            var actionHost = '';
            try { actionHost = new URL(t.getAttribute('formaction') || (form && form.getAttribute('action')) || location.href, location.href).host; } catch (e) {}
            return {host: location.host || location.protocol, actionHost: actionHost, labels: labels, choice: choice, submits: submits, posts: method === 'post', fillable: fillable,
                    sensitive: sensitive, fields: fields, more: more, digest: h.toString(16) + '-' + text.length};
        })(el);
        """
    }
}
