import Foundation

enum FormLibrary {
    static let fieldProperties = [
        "alignment", "borderStyle", "borderColor", "buttonAlignX", "buttonAlignY", "buttonFitBounds", "buttonPosition",
        "buttonScaleHow", "buttonScaleWhen", "calcOrderIndex", "charLimit", "comb", "commitOnSelChange", "currentValueIndices",
        "defaultStyle", "defaultValue", "doNotScroll", "doNotSpellCheck", "delay", "display", "editable", "exportValues",
        "fileSelect", "fillColor", "hidden", "highlight", "lineWidth", "borderWidth", "multiline", "multipleSelection", "name",
        "numItems", "page", "password", "print", "radiosInUnison", "readonly", "rect", "required", "richText", "richValue",
        "rotation", "strokeColor", "style", "submitName", "fgColor", "textColor", "textFont", "textSize", "type", "userName",
        "value", "valueAsString"
    ]
    static let fieldMethods = [
        "getItemAt", "insertItemAt", "clearItems", "deleteItemAt", "setItems", "checkThisBox", "isBoxChecked", "defaultIsChecked",
        "buttonSetCaption", "buttonGetCaption", "buttonImportIcon", "setFocus", "setAction"
    ]
    static let docMethods = [
        "calculateNow",
        "deletePages",
        "gotoNamedDest",
        "getNthFieldName",
        "mailDoc",
        "mailForm",
        "resetForm",
        "submitForm"
    ]
    static let docProperties = ["calculate", "documentFileName", "external", "numPages", "pageNum", "numFields", "URL", "xfa"]

    static var strings: [String: String] {
        [
            "IDS_GREATER_THAN": String(localized: "Invalid value: must be greater than or equal to %s."),
            "IDS_GT_AND_LT": String(localized: "Invalid value: must be greater than or equal to %s and less than or equal to %s."),
            "IDS_LESS_THAN": String(localized: "Invalid value: must be less than or equal to %s."),
            "IDS_INVALID_MONTH": String(localized: "** Invalid **"),
            "IDS_INVALID_DATE": String(localized: "Invalid date/time. Field [ %s ] should match format %s."),
            "IDS_INVALID_VALUE": String(localized: "The value entered does not match the format of the field"),
            "IDS_INVALID_MASK": String(localized: "The value entered does not match the format of the field [ %s ] should be %s")
        ]
    }

    static let bridge = #"""
    globalThis.__bridge = (function (host, names) {
        var stack = [];
        var slice = Array.prototype.slice;
        Object.defineProperty(globalThis, "event", { get: function () { return stack[stack.length - 1]; } });

        function Field(name) {
            Object.defineProperty(this, "__name", { value: name });
        }
        function field(name) {
            return new Field(name);
        }
        names.fieldProperties.forEach(function (prop) {
            Object.defineProperty(Field.prototype, prop, {
                get: function () { return host.get(this.__name, prop); },
                set: function (value) { host.set(this.__name, prop, value); }
            });
        });
        Object.defineProperty(Field.prototype, "doc", { get: function () { return globalThis; } });
        names.fieldMethods.forEach(function (name) {
            Field.prototype[name] = function () { return host.call(this.__name, name, slice.call(arguments)); };
        });
        Field.prototype.getArray = function () { return host.call(this.__name, "getArray", []).map(field); };

        globalThis.getField = function (name) { return host.has(String(name)) ? field(String(name)) : null; };
        names.docMethods.forEach(function (name) {
            globalThis[name] = function () { return host.doc(name, slice.call(arguments)); };
        });
        names.docProperties.forEach(function (prop) {
            Object.defineProperty(globalThis, prop, {
                get: function () { return host.docGet(prop); },
                set: function (value) { host.docSet(prop, value); }
            });
        });

        var app = {
            alert: function (cMsg, nIcon, nType, cTitle) {
                if (cMsg !== null && typeof cMsg == "object") {
                    nIcon = cMsg.nIcon; nType = cMsg.nType; cTitle = cMsg.cTitle; cMsg = cMsg.cMsg;
                }
                return host.alert(String(cMsg), nIcon === undefined ? 0 : +nIcon, +nType || 0, cTitle == null ? "" : String(cTitle));
            },
            beep: function () { host.beep(); },
            launchURL: function () {},
            mailMsg: function () {},
            openDoc: function () { return null; }
        };
        Object.keys(names.app).forEach(function (prop) {
            Object.defineProperty(app, prop, { value: names.app[prop], enumerable: true });
        });
        globalThis.app = app;
        globalThis.console = {
            println: function (message) { host.println(String(message)); },
            clear: function () {},
            hide: function () {},
            show: function () {}
        };
        return {
            field: field,
            push: function (event) { stack.push(event); },
            pop: function () { stack.pop(); }
        };
    })(__host, __names);
    delete globalThis.__host;
    delete globalThis.__names;
    """#

    static let util = #"""
    var ADBE = { Viewer_Value_Asked: true };

    var util = (function () {
        var months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
            "November", "December"];
        var days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
        var separators = [[",", "."], ["", "."], [".", ","], ["", ","], ["'", "."]];
        var standard = ["D:yyyymmddHHMMss", "yyyy.mm.dd HH:MM:ss", "m/d/yy h:MM:ss tt"];
        var tokens = "\\\\([\\s\\S])|mmmm|mmm|mm|m|dddd|ddd|dd|d|yyyy|yy|HH|H|hh|h|MM|M|ss|s|tt|t";
        var numbers = { mm: "m", m: "m", dd: "d", d: "d", yyyy: "y", yy: "y", HH: "H", H: "H", hh: "H", h: "H", MM: "M", M: "M",
            ss: "s", s: "s" };

        function pad(value, width) {
            var text = String(value);
            while (text.length < width) text = "0" + text;
            return text;
        }

        function group(digits, separator) {
            var out = "";
            while (separator && digits.length > 3) {
                out = separator + digits.slice(-3) + out;
                digits = digits.slice(0, -3);
            }
            return digits + out;
        }

        function number(arg, conv, style, flags, precision) {
            var value = Number(arg);
            if (conv == "d") value = Math.trunc(value);
            var fixed = Math.abs(value).toFixed(conv == "d" ? 0 : precision === undefined ? 6 : +precision);
            var pair = separators[style === undefined ? 1 : +style] || separators[1];
            var parts = fixed.split(".");
            var out = group(parts[0], pair[0]);
            if (parts.length > 1) out += pair[1] + parts[1];
            else if (conv == "f" && flags.indexOf("#") >= 0) out += pair[1];
            if (value < 0 && /[1-9]/.test(fixed)) return ["-", out];
            return [flags.indexOf("+") >= 0 ? "+" : flags.indexOf(" ") >= 0 ? " " : "", out];
        }

        function printf(format) {
            var args = arguments, next = 1;
            return String(format).replace(/%(?:,(\d))?([+ 0#]*)(\d*)(?:\.(\d+))?([dfsx%])/g,
                function (match, style, flags, width, precision, conv) {
                    if (conv == "%") return "%";
                    var arg = args[next++], sign = "", out;
                    if (conv == "s") {
                        out = arg == null ? "" : String(arg);
                    } else if (conv == "x") {
                        out = (Math.trunc(Number(arg)) >>> 0).toString(16).toUpperCase();
                        if (flags.indexOf("#") >= 0) out = "0x" + out;
                    } else {
                        var parts = number(arg, conv, style, flags, precision);
                        sign = parts[0];
                        out = parts[1];
                        if (flags.indexOf("0") >= 0) while (sign.length + out.length < +width) out = "0" + out;
                    }
                    out = sign + out;
                    while (out.length < +width) out = " " + out;
                    return out;
                });
        }

        function printd(format, date) {
            if (typeof format == "number") format = standard[format];
            if (!(date instanceof Date)) date = new Date(date);
            if (isNaN(date.getTime())) return "";
            return String(format).replace(new RegExp(tokens, "g"), function (match, escaped) {
                if (escaped !== undefined) return escaped;
                var hours = date.getHours();
                switch (match) {
                case "mmmm": return months[date.getMonth()];
                case "mmm": return months[date.getMonth()].slice(0, 3);
                case "mm": return pad(date.getMonth() + 1, 2);
                case "m": return String(date.getMonth() + 1);
                case "dddd": return days[date.getDay()];
                case "ddd": return days[date.getDay()].slice(0, 3);
                case "dd": return pad(date.getDate(), 2);
                case "d": return String(date.getDate());
                case "yyyy": return pad(date.getFullYear(), 4);
                case "yy": return pad(date.getFullYear() % 100, 2);
                case "HH": return pad(hours, 2);
                case "H": return String(hours);
                case "hh": return pad(hours % 12 || 12, 2);
                case "h": return String(hours % 12 || 12);
                case "MM": return pad(date.getMinutes(), 2);
                case "M": return String(date.getMinutes());
                case "ss": return pad(date.getSeconds(), 2);
                case "s": return String(date.getSeconds());
                case "tt": return hours < 12 ? "am" : "pm";
                default: return hours < 12 ? "a" : "p";
                }
            });
        }

        function scand(format, text) {
            if (typeof format == "number") format = standard[format];
            text = String(text);
            var parts = { y: new Date().getFullYear(), m: 0, d: 1, H: 0, M: 0, s: 0 }, pm = null, at = 0, match;
            var scanner = new RegExp(tokens + "|[\\s\\S]", "g");
            function digits(max) {
                var found = /^\d+/.exec(text.substr(at, max));
                if (!found) return null;
                at += found[0].length;
                return +found[0];
            }
            function name(list) {
                var rest = text.substr(at).toLowerCase();
                for (var i = 0; i < list.length; i++) {
                    var full = list[i].toLowerCase();
                    var length = rest.indexOf(full) == 0 ? full.length : rest.indexOf(full.slice(0, 3)) == 0 ? 3 : 0;
                    if (length) {
                        at += length;
                        return i;
                    }
                }
                return null;
            }
            while ((match = scanner.exec(String(format)))) {
                var token = match[0], value;
                if (token == "mmmm" || token == "mmm") {
                    if ((parts.m = name(months)) === null) return null;
                } else if (token == "dddd" || token == "ddd") {
                    if (name(days) === null) return null;
                } else if (token == "tt" || token == "t") {
                    var marker = /^([ap])m?/i.exec(text.substr(at));
                    if (!marker) return null;
                    pm = marker[1].toLowerCase() == "p";
                    at += marker[0].length;
                } else if (Object.prototype.hasOwnProperty.call(numbers, token)) {
                    if ((value = digits(token == "yyyy" ? 4 : 2)) === null) return null;
                    parts[numbers[token]] = token == "mm" || token == "m" ? value - 1 : token == "yy" ? AFDateHorizon(value) : value;
                } else if (text.charAt(at) == (match[1] !== undefined ? match[1] : token)) {
                    at++;
                }
            }
            if (pm !== null) parts.H = parts.H % 12 + (pm ? 12 : 0);
            var date = new Date(2000, 0, 1, parts.H, parts.M, parts.s);
            date.setFullYear(parts.y, parts.m, parts.d);
            return date.getMonth() == parts.m && date.getDate() == parts.d ? date : null;
        }

        function printx(format, source) {
            format = String(format);
            source = String(source);
            var out = "", at = 0, mode = 0;
            function cased(text) {
                return mode == 1 ? text.toUpperCase() : mode == 2 ? text.toLowerCase() : text;
            }
            function take(pattern) {
                while (at < source.length) {
                    var ch = source.charAt(at++);
                    if (pattern.test(ch)) return ch;
                }
                return "";
            }
            for (var i = 0; i < format.length; i++) {
                var spec = format.charAt(i);
                switch (spec) {
                case "?": out += cased(source.charAt(at++)); break;
                case "X": out += cased(take(/[A-Za-z0-9]/)); break;
                case "A": out += cased(take(/[A-Za-z]/)); break;
                case "9": out += take(/\d/); break;
                case "*": out += cased(source.slice(at)); at = source.length; break;
                case "\\": out += format.charAt(++i); break;
                case ">": mode = 1; break;
                case "<": mode = 2; break;
                case "=": mode = 0; break;
                default: out += spec;
                }
            }
            return out;
        }

        return { printf: printf, printd: printd, scand: scand, printx: printx };
    })();
    """#
}
