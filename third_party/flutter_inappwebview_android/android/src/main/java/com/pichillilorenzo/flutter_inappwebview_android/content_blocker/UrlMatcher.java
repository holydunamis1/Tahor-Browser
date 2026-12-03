package com.pichillilorenzo.flutter_inappwebview_android.content_blocker;

import java.util.HashSet;
import java.util.Locale;
import java.util.Set;
import java.util.regex.Pattern;
import java.util.regex.PatternSyntaxException;

/**
 * TAHOR PATCH 3 (see third_party/flutter_inappwebview_android/PATCHES.md).
 *
 * Upstream tested every rule's regular expression against every request, in
 * turn. With a real blocklist that is hundreds of expressions per request, and a
 * page of 100 resources took 2.6 times as long to load. This class answers the
 * same question, "does this rule's url-filter match this address?", in less time,
 * and gives the same answer.
 *
 * The url-filter string of a rule is one of three things:
 *
 * <ul>
 *   <li>a plain regular expression, matched against the whole address, as
 *       upstream does;</li>
 *   <li>{@code MARK 'H' host,host,...}: the rule matches an address whose host is
 *       one of the hosts or a subdomain of one. Looked up in a hash set;</li>
 *   <li>{@code MARK 'P' record RS record ...}, each record being
 *       {@code literal US regex}: the regular expression is tried only when the
 *       address contains the literal (which every address the expression can
 *       match must contain), and is compiled the first time it is needed.</li>
 * </ul>
 *
 * The app writes the second and third forms; the ASCII control characters keep
 * them from ever being a valid expression of the first form by accident.
 */
final class UrlMatcher {
    static final char MARK = (char) 1;
    static final char RECORD = (char) 30;
    static final char UNIT = (char) 31;

    private final Pattern plain;
    private final Set<String> hosts;
    private final String[] literals;
    private final String[] regexes;
    private final Pattern[] compiled;
    private final boolean[] broken;
    private final int flags;

    private UrlMatcher(Pattern plain, Set<String> hosts, String[] literals, String[] regexes, int flags) {
        this.plain = plain;
        this.hosts = hosts;
        this.literals = literals;
        this.regexes = regexes;
        this.flags = flags;
        this.compiled = regexes == null ? null : new Pattern[regexes.length];
        this.broken = regexes == null ? null : new boolean[regexes.length];
    }

    static UrlMatcher parse(String urlFilter, int flags) {
        if (urlFilter.length() >= 2 && urlFilter.charAt(0) == MARK) {
            char kind = urlFilter.charAt(1);
            String body = urlFilter.substring(2);
            if (kind == 'H') {
                Set<String> set = new HashSet<>();
                for (String host : body.split(",")) {
                    if (!host.isEmpty()) {
                        set.add(host.toLowerCase(Locale.ROOT));
                    }
                }
                return new UrlMatcher(null, set, null, null, flags);
            }
            if (kind == 'P') {
                String[] records = body.isEmpty() ? new String[0] : body.split(String.valueOf(RECORD), -1);
                String[] lits = new String[records.length];
                String[] regs = new String[records.length];
                for (int i = 0; i < records.length; i++) {
                    int unit = records[i].indexOf(UNIT);
                    lits[i] = unit < 0 ? "" : records[i].substring(0, unit).toLowerCase(Locale.ROOT);
                    regs[i] = unit < 0 ? records[i] : records[i].substring(unit + 1);
                }
                return new UrlMatcher(null, null, lits, regs, flags);
            }
        }
        return new UrlMatcher(Pattern.compile(urlFilter, flags), null, null, null, flags);
    }

    /** The compiled expression when this is a plain url-filter, else null. */
    Pattern plainPattern() {
        return plain;
    }

    /**
     * @param url      the whole address
     * @param urlLower the address in lower case (computed once per request)
     * @param host     the host of the address, or null
     */
    boolean matches(String url, String urlLower, String host) {
        if (plain != null) {
            return plain.matcher(url).matches();
        }
        if (hosts != null) {
            if (host == null) {
                return false;
            }
            String h = host.toLowerCase(Locale.ROOT);
            int start = 0;
            while (true) {
                if (hosts.contains(start == 0 ? h : h.substring(start))) {
                    return true;
                }
                int dot = h.indexOf('.', start);
                if (dot < 0) {
                    return false;
                }
                start = dot + 1;
            }
        }
        for (int i = 0; i < regexes.length; i++) {
            if (broken[i]) {
                continue;
            }
            if (!literals[i].isEmpty() && !urlLower.contains(literals[i])) {
                continue;
            }
            Pattern p = compiled[i];
            if (p == null) {
                try {
                    p = Pattern.compile(regexes[i], flags);
                } catch (PatternSyntaxException e) {
                    broken[i] = true;
                    continue;
                }
                compiled[i] = p;
            }
            if (p.matcher(url).matches()) {
                return true;
            }
        }
        return false;
    }
}
