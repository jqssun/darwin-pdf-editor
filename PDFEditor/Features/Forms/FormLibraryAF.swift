import Foundation

extension FormLibrary {
    static let constants = #"""
    var IDS_LANGUAGE = "ENU";
    var IDS_AM = "am";
    var IDS_PM = "pm";
    var IDS_MONTH_INFO = "January[1]February[2]March[3]April[4]May[5]June[6]July[7]August[8]September[9]October[10]" +
        "November[11]December[12]Sept[9]Jan[1]Feb[2]Mar[3]Apr[4]Jun[6]Jul[7]Aug[8]Sep[9]Oct[10]Nov[11]Dec[12]";

    var color = {
        transparent: ["T"], black: ["G", 0], white: ["G", 1], dkGray: ["G", 0.25], gray: ["G", 0.5], ltGray: ["G", 0.75],
        red: ["RGB", 1, 0, 0], green: ["RGB", 0, 1, 0], blue: ["RGB", 0, 0, 1],
        cyan: ["CMYK", 1, 0, 0, 0], magenta: ["CMYK", 0, 1, 0, 0], yellow: ["CMYK", 0, 0, 1, 0],
        convert: ColorConvert, equal: ColorEqual
    };
    var font = {
        Times: "Times-Roman", TimesB: "Times-Bold", TimesI: "Times-Italic", TimesBI: "Times-BoldItalic",
        Helv: "Helvetica", HelvB: "Helvetica-Bold", HelvI: "Helvetica-Oblique", HelvBI: "Helvetica-BoldOblique",
        Cour: "Courier", CourB: "Courier-Bold", CourI: "Courier-Oblique", CourBI: "Courier-BoldOblique",
        Symbol: "Symbol", ZapfD: "ZapfDingbats", KaGo: "HeiseiKakuGo-W5-UniJIS-UCS2-H", KaMi: "HeiseiMin-W3-UniJIS-UCS2-H"
    };
    var border = { s: "solid", d: "dashed", b: "beveled", i: "inset", u: "underline" };
    var style = { ch: "check", cr: "cross", di: "diamond", ci: "circle", st: "star", sq: "square" };
    var highlight = { n: "none", i: "invert", p: "push", o: "outline" };
    var zoomtype = { none: "NoVary", fitW: "FitWidth", fitH: "FitHeight", fitP: "FitPage", fitV: "FitVisibleWidth", pref: "Preferred" };
    var cursor = { visible: 0, hidden: 1, delay: 2 };
    var trans = {
        blindsH: "Blinds Horizontal", blindsV: "Blinds Vertical", boxI: "Box In", boxO: "Box Out", dissolve: "Dissolve",
        glitterD: "Glitter Down", glitterR: "Glitter Right", glitterRD: "Glitter Right-Down", none: "No Transition",
        random: "Random Transition", replace: "Replace", splitHI: "Split Horizontal In", splitHO: "Split Horizontal Out",
        splitVI: "Split Vertical In", splitVO: "Split Vertical Out", wipeD: "Wipe Down", wipeL: "Wipe Left", wipeR: "Wipe Right",
        wipeU: "Wipe Up"
    };
    var position = { textOnly: 0, iconOnly: 1, iconTextV: 2, textIconV: 3, iconTextH: 4, textIconH: 5, overlay: 6 };
    var scaleWhen = { always: 0, never: 1, tooBig: 2, tooSmall: 3 };
    var scaleHow = { proportional: 0, anamorphic: 1 };
    var display = { visible: 0, hidden: 1, noPrint: 2, noView: 3 };

    function ColorConvert(value, space) {
        var gray = function (c) { return 0.3 * c[1] + 0.59 * c[2] + 0.11 * c[3]; };
        if (space == "G" && value[0] == "RGB") return ["G", gray(value)];
        if (space == "G" && value[0] == "CMYK") return ["G", 1 - Math.min(1, gray(value) + value[4])];
        if (space == "RGB" && value[0] == "G") return ["RGB", value[1], value[1], value[1]];
        if (space == "RGB" && value[0] == "CMYK") {
            var part = function (i) { return 1 - Math.min(1, value[i] + value[4]); };
            return ["RGB", part(1), part(2), part(3)];
        }
        if (space == "CMYK" && value[0] == "G") return ["CMYK", 0, 0, 0, 1 - value[1]];
        if (space == "CMYK" && value[0] == "RGB") return ["CMYK", 1 - value[1], 1 - value[2], 1 - value[3], 0];
        return value;
    }

    function ColorEqual(a, b) {
        if (a[0] == "G") a = ColorConvert(a, b[0]);
        else b = ColorConvert(b, a[0]);
        if (a[0] != b[0] || a.length != b.length) return false;
        for (var i = 1; i < a.length; i++) if (a[i] != b[i]) return false;
        return true;
    }
    """#

    static let aform = #"""
    function AFBuildRegExps(patterns) {
        return patterns.map(function (pattern) { return new RegExp("^(?:" + pattern + ")$", "i"); });
    }
    var AFNumberDotSepEntryRegExp = AFBuildRegExps(["[+-]?\\d*\\.?\\d*"]);
    var AFNumberDotSepCommitRegExp = AFBuildRegExps(["[+-]?\\d+(\\.\\d+)?", "[+-]?\\.\\d+", "[+-]?\\d+\\."]);
    var AFNumberCommaSepEntryRegExp = AFBuildRegExps(["[+-]?\\d*,?\\d*"]);
    var AFNumberCommaSepCommitRegExp = AFBuildRegExps(["[+-]?\\d+([.,]\\d+)?", "[+-]?[.,]\\d+", "[+-]?\\d+[.,]"]);
    var AFZipEntryRegExp = AFBuildRegExps(["\\d{0,5}"]);
    var AFZipCommitRegExp = AFBuildRegExps(["\\d{5}"]);
    var AFZip4EntryRegExp = AFBuildRegExps(["\\d{0,5}(\\.|[- ])?\\d{0,4}"]);
    var AFZip4CommitRegExp = AFBuildRegExps(["\\d{5}(\\.|[- ])?\\d{4}"]);
    var AFPhoneEntryRegExp = AFBuildRegExps([
        "\\d{0,3}(\\.|[- ])?\\d{0,3}(\\.|[- ])?\\d{0,4}", "\\(\\d{0,3}", "\\(\\d{0,3}\\)(\\.|[- ])?\\d{0,3}(\\.|[- ])?\\d{0,4}",
        "\\(\\d{0,3}(\\.|[- ])?\\d{0,3}(\\.|[- ])?\\d{0,4}", "\\d{0,3}\\)(\\.|[- ])?\\d{0,3}(\\.|[- ])?\\d{0,4}", "011(\\.|[- \\d])*"
    ]);
    var AFPhoneCommitRegExp = AFBuildRegExps([
        "\\d{3}(\\.|[- ])?\\d{4}", "\\d{3}(\\.|[- ])?\\d{3}(\\.|[- ])?\\d{4}", "\\(\\d{3}\\)(\\.|[- ])?\\d{3}(\\.|[- ])?\\d{4}",
        "011(\\.|[- \\d])*"
    ]);
    var AFSSNEntryRegExp = AFBuildRegExps(["\\d{0,3}(\\.|[- ])?\\d{0,2}(\\.|[- ])?\\d{0,4}"]);
    var AFSSNCommitRegExp = AFBuildRegExps(["\\d{3}(\\.|[- ])?\\d{2}(\\.|[- ])?\\d{4}"]);
    var AFMonthNames = IDS_MONTH_INFO.split(/\[\d+\]/).filter(Boolean);
    var AFOldDateFormats = ["m/d", "m/d/yy", "mm/dd/yy", "mm/yy", "d-mmm", "d-mmm-yy", "dd-mmm-yy", "yy-mm-dd", "mmm-yy", "mmmm-yy",
        "mmm d, yyyy", "mmmm d, yyyy", "m/d/yy h:MM tt", "m/d/yy HH:MM"];
    var AFTimeFormats = ["HH:MM", "h:MM tt", "HH:MM:ss", "h:MM:ss tt"];

    function AFExactMatch(patterns, string) {
        if (!string.length) return true;
        for (var i = 0; i < patterns.length; i++) if (patterns[i].test(string)) return i + 1;
        return 0;
    }

    function AFExtractNums(string) {
        string = String(string);
        if (string.charAt(0) == "." || string.charAt(0) == ",") string = "0" + string;
        return string.match(/\d+/g);
    }

    function AFMakeNumber(value) {
        if (typeof value == "number") return value;
        if (typeof value != "string") return null;
        var nums = AFExtractNums(value);
        if (!nums) return null;
        var joined = nums.join(".");
        if (value.indexOf("-.") >= 0) joined = "0." + joined;
        return joined * (value.indexOf("-") >= 0 ? -1 : 1);
    }

    function AFExtractRegExp(pattern, string) {
        var match = pattern.exec(string);
        return match ? [string.slice(0, match.index) + string.slice(match.index + match[0].length), match[0]] : null;
    }

    function AFMakeArrayFromList(list) {
        return typeof list == "string" ? list.split(/,[ ]?/) : list;
    }

    function AFMergeChange(event) {
        var value = event.value;
        if (event.willCommit) return value;
        var start = event.selStart >= 0 ? value.substring(0, event.selStart) : "";
        var end = event.selEnd >= 0 && event.selEnd <= value.length ? value.substring(event.selEnd) : "";
        return start + event.change + end;
    }

    function AFInvalid(message) {
        if (event.willCommit) app.alert(message || IDS_INVALID_VALUE + " [ " + event.target.name + " ]", 0);
        else app.beep(0);
        event.rc = false;
    }

    function AFExtractTime(string) {
        var pm = AFExtractRegExp(new RegExp(IDS_PM, "i"), string);
        if (pm) string = pm[0];
        var am = AFExtractRegExp(new RegExp(IDS_AM, "i"), string);
        if (am) string = am[0];
        var time = AFExtractRegExp(/\d{1,2}:\d{1,2}:\d{1,2}/, string) || AFExtractRegExp(/\d{1,2}:\d{1,2}/, string);
        if (time && pm) time[1] += pm[1];
        return time;
    }

    function AFGetMonthIndex(name) {
        var match = name && new RegExp(name + "\\[(\\d+)\\]", "i").exec(IDS_MONTH_INFO);
        return match ? +match[1] : 0;
    }

    function AFMatchMonth(string) {
        for (var i = 0; i < AFMonthNames.length; i++) {
            var match = new RegExp(AFMonthNames[i], "i").exec(string);
            if (match) return AFGetMonthIndex(match[0]);
        }
        return 0;
    }

    function AFGetMonthString(index) {
        var match = new RegExp("(\\w+)\\[" + index + "\\]").exec(IDS_MONTH_INFO);
        return match ? match[1] : IDS_INVALID_MONTH;
    }

    function AFParseTime(string, date) {
        if (!date) {
            date = new Date();
            date.setHours(0, 0, 0, 0);
        }
        if (!string) return date;
        var nums = AFExtractNums(string);
        if (!nums || nums.length < 2 || nums.length > 3) return null;
        var hour = +nums[0], minute = +nums[1], second = nums.length == 3 ? +nums[2] : 0;
        if (new RegExp(IDS_PM, "i").test(string)) {
            if (hour < 12) hour += 12;
        } else if (new RegExp(IDS_AM, "i").test(string) && hour >= 12) {
            hour -= 12;
        }
        date.setHours(hour, minute, second);
        return date.getHours() == hour && date.getMinutes() == minute && date.getSeconds() == second ? date : null;
    }

    function AFDateFromYMD(year, month, day) {
        var date = new Date();
        date.setHours(0, 0, 0, 0);
        date.setFullYear(year, month, day);
        return date.getFullYear() == year && date.getMonth() == month && date.getDate() == day ? date : null;
    }

    function AFDateHorizon(year) {
        if (year >= 50 && year < 100) return year + 1900;
        if (year >= 0 && year < 50) return year + 2000;
        return year;
    }

    function AFParseDateYCount(format) {
        return String(format).replace(/\\[\s\S]/g, "").split("y").length - 1;
    }

    function AFParseDateOrder(format) {
        var order = "";
        String(format).replace(/\\[\s\S]/g, "").replace(/[mdy]/g, function (ch) {
            if (order.indexOf(ch) < 0) order += ch;
        });
        ["m", "d", "y"].forEach(function (ch) { if (order.indexOf(ch) < 0) order += ch; });
        return order;
    }

    function AFBreakDigits(string, format) {
        if (!/^\d+$/.test(string)) return string;
        var parts = [], at = 0, i = 0;
        while (i < format.length) {
            var ch = format.charAt(i), count = 1;
            while (format.charAt(i + count) == ch) count++;
            if (!((ch == "m" || ch == "d") && count == 2 || ch == "y" && (count == 2 || count == 4))) break;
            parts.push(string.substr(at, count));
            at += count;
            i += count;
        }
        parts.push(string.substr(at));
        return parts.join(" ");
    }

    function AFParseDateEx(string, format) {
        var date = new Date();
        date.setHours(12, 0, 0, 0);
        if (!string) return date;
        var count = AFParseDateYCount(format), order = AFParseDateOrder(format);
        var time = AFExtractTime(string);
        if (time) string = time[0];
        string = AFBreakDigits(string, String(format));
        var nums = AFExtractNums(string), month = AFMatchMonth(string);
        if (!nums || nums.length > 3) return null;
        var year = function (value) {
            value = +value;
            if (count > 2 && value < 100 || count >= 4 && Math.abs(value - 1970) > 285616) return null;
            return AFDateHorizon(value);
        };
        var before = function (a, b) { return order.indexOf(a) < order.indexOf(b); };
        var y = date.getFullYear(), m = date.getMonth(), d = date.getDate();
        if (nums.length == 3) {
            y = year(nums[order.indexOf("y")]);
            m = nums[order.indexOf("m")] - 1;
            d = +nums[order.indexOf("d")];
        } else if (nums.length == 2 && month) {
            y = year(nums[before("y", "d") ? 0 : 1]);
            m = month - 1;
            d = +nums[before("y", "d") ? 1 : 0];
        } else if (nums.length == 2 && before("y", "d")) {
            y = year(nums[before("y", "m") ? 0 : 1]);
            m = nums[before("y", "m") ? 1 : 0] - 1;
            d = 1;
        } else if (nums.length == 2) {
            m = nums[before("d", "m") ? 1 : 0] - 1;
            d = +nums[before("d", "m") ? 0 : 1];
        } else if (month && before("y", "d")) {
            y = year(nums[0]);
            m = month - 1;
            d = 1;
        } else if (month) {
            m = month - 1;
            d = +nums[0];
        } else if (order.charAt(0) == "y") {
            y = year(nums[0]);
        } else if (order.charAt(0) == "m") {
            m = nums[0] - 1;
        } else {
            d = +nums[0];
        }
        if (y === null) return null;
        date = AFDateFromYMD(y, m, d);
        return date && time ? AFParseTime(time[1], date) : date;
    }

    function AFParseDateWithPDF(value, pdf) {
        return AFParseDateEx(value, AFOldDateFormats[pdf]);
    }

    function AFParseDay(string) {
        var nums = AFExtractNums(string);
        return nums && nums.length == 1 && nums[0] >= 1 && nums[0] <= 31 ? +nums[0] : null;
    }

    function AFRange_Validate(bGreaterThan, nGreaterThan, bLessThan, nLessThan) {
        if (event.value == "") return;
        var error = "";
        if (bGreaterThan && bLessThan) {
            if (event.value < nGreaterThan || event.value > nLessThan) error = util.printf(IDS_GT_AND_LT, nGreaterThan, nLessThan);
        } else if (bGreaterThan) {
            if (event.value < nGreaterThan) error = util.printf(IDS_GREATER_THAN, nGreaterThan);
        } else if (bLessThan) {
            if (event.value > nLessThan) error = util.printf(IDS_LESS_THAN, nLessThan);
        }
        if (error) {
            app.alert(error, 0);
            event.rc = false;
        }
    }

    function AFSimpleInit(cFunction) {
        return cFunction == "PRD" ? 1 : 0;
    }

    function AFSimple(cFunction, nValue1, nValue2) {
        nValue1 = 1 * nValue1;
        nValue2 = 1 * nValue2;
        switch (cFunction) {
        case "AVG": case "SUM": return nValue1 + nValue2;
        case "PRD": return nValue1 * nValue2;
        case "MIN": return Math.min(nValue1, nValue2);
        case "MAX": return Math.max(nValue1, nValue2);
        default: return nValue1;
        }
    }

    function AFSimple_Calculate(cFunction, cFields) {
        var value = AFSimpleInit(cFunction), count = 0, names = AFMakeArrayFromList(cFields);
        for (var i = 0; i < names.length; i++) {
            var field = getField(names[i]), fields = field ? field.getArray() : [];
            for (var j = 0; j < fields.length; j++) {
                var number = AFMakeNumber(fields[j].value);
                if (i == 0 && j == 0 && (cFunction == "MIN" || cFunction == "MAX")) value = number;
                value = AFSimple(cFunction, value, number);
                count++;
            }
        }
        if (cFunction == "AVG" && count > 0) value /= count;
        event.value = value;
    }

    function AFNumber_Keystroke(nDec, sepStyle, negStyle, currStyle, strCurrency, bCurrencyPrepend) {
        var value = AFMergeChange(event);
        if (!value) return;
        var comma = sepStyle > 1;
        var patterns = event.willCommit ? comma ? AFNumberCommaSepCommitRegExp : AFNumberDotSepCommitRegExp
            : comma ? AFNumberCommaSepEntryRegExp : AFNumberDotSepEntryRegExp;
        if (!AFExactMatch(patterns, value)) AFInvalid();
    }

    function AFPercent_Keystroke(nDec, sepStyle) {
        AFNumber_Keystroke(nDec, sepStyle, 0, 0, "", true);
    }

    function AFSpecial_Keystroke(psf) {
        var value = AFMergeChange(event);
        if (!value) return;
        var patterns = [[AFZipEntryRegExp, AFZipCommitRegExp], [AFZip4EntryRegExp, AFZip4CommitRegExp],
            [AFPhoneEntryRegExp, AFPhoneCommitRegExp], [AFSSNEntryRegExp, AFSSNCommitRegExp]][psf];
        if (patterns && !AFExactMatch(patterns[event.willCommit ? 1 : 0], value)) AFInvalid();
    }

    function AFSpecial_KeystrokeEx(mask) {
        mask = mask ? String(mask) : "";
        var value = AFMergeChange(event);
        if (!mask || !value) return;
        var tests = { "9": /\d/, "A": /[A-Za-z]/, "O": /[A-Za-z0-9]/, "X": /[^\x00-\x1f]/ };
        var valid = value.length <= mask.length && !(event.willCommit && value.length < mask.length);
        var fill = "", at = 0;
        for (var i = 0; valid && i < mask.length && at < value.length; i++) {
            var spec = mask.charAt(i), ch = value.charAt(at), test = tests[spec];
            if (test) {
                valid = test.test(ch);
                if (valid && fill) fill += ch;
                at++;
            } else if (!fill && ch == spec) {
                at++;
            } else {
                fill += spec;
            }
        }
        if (!valid) {
            event.rc = false;
            app.alert(util.printf(IDS_INVALID_MASK, event.target.name, mask), 0);
        } else if (fill) {
            event.change = fill;
        }
    }

    function AFDate_KeystrokeEx(cFormat) {
        if (!event.willCommit) return;
        var value = AFMergeChange(event);
        var valid = cFormat == "d" || cFormat == "dd" ? AFParseDay(value) != null : AFParseDateEx(value, cFormat) != null;
        if (!valid) AFInvalid(util.printf(IDS_INVALID_DATE, event.target.name, cFormat));
    }

    function AFDate_Keystroke(pdf) {
        AFDate_KeystrokeEx(AFOldDateFormats[pdf]);
    }

    function AFTime_Keystroke(ptf) {
        if (event.willCommit && !AFParseTime(event.value, null)) AFInvalid();
    }

    function AFNumber_Format(nDec, sepStyle, negStyle, currStyle, strCurrency, bCurrencyPrepend) {
        var value = AFMakeNumber(event.value);
        if (value == null) {
            event.value = "";
            return;
        }
        var negative = value < 0, currency = String(strCurrency || "").replace(/%/g, "%%");
        var format = "%," + sepStyle + "." + nDec + "f";
        format = bCurrencyPrepend ? currency + format : format + currency;
        if (negative && (negStyle == 2 || negStyle == 3)) format = "(" + format + ")";
        if (negStyle != 0 || bCurrencyPrepend) value = Math.abs(value);
        if (negStyle == 1 || negStyle == 3) event.target.textColor = negative ? color.red : color.black;
        var text = util.printf(format, value);
        event.value = negative && bCurrencyPrepend && negStyle == 0 ? "-" + text : text;
    }

    function AFPercent_Format(nDec, sepStyle) {
        event.value = util.printf("%," + sepStyle + "." + nDec + "f", AFMakeNumber(event.value) * 100) + "%";
    }

    function AFSpecial_Format(psf) {
        var value = event.value;
        if (!value) return;
        var format = ["99999", "99999-9999", "999-9999", "999-99-9999"][psf];
        if (psf == 2 && util.printx("9999999999", value).length >= 10) format = "(999) 999-9999";
        if (format) event.value = util.printx(format, value);
    }

    function AFDate_FormatEx(cFormat) {
        if (!event.value) return;
        if (cFormat == "d" || cFormat == "dd") {
            var day = AFParseDay(event.value);
            event.value = day ? String(day) : "";
            return;
        }
        var date = AFParseDateEx(event.value, cFormat);
        event.value = date ? util.printd(cFormat, date) : "";
    }

    function AFDate_Format(pdf) {
        AFDate_FormatEx(AFOldDateFormats[pdf]);
    }

    function AFTime_Format(ptf) {
        if (!event.value) return;
        var date = AFParseTime(event.value, null);
        event.value = date ? util.printd(AFTimeFormats[ptf], date) : "";
    }

    function AFSignatureLock(doc, cOperation, cFields, bLock) {
        var names = AFMakeArrayFromList(cFields);
        if (cOperation != "THESE") {
            for (var i = 0; i < doc.numFields; i++) doc.getField(doc.getNthFieldName(i)).readonly = bLock;
        }
        if (cOperation == "EXCEPT") bLock = !bLock;
        if (cOperation == "THESE" || cOperation == "EXCEPT" && !bLock) {
            names.forEach(function (name) {
                var field = doc.getField(name);
                (field ? field.getArray() : []).forEach(function (kid) { kid.readonly = bLock; });
            });
        }
    }

    function AFSignature_Format(cOperation, cFields) {
        AFSignatureLock(this, cOperation, cFields, event.value != "");
    }
    """#
}
