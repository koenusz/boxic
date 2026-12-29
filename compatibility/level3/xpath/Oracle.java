// Regenerate with the pinned Saxon-HE jar, as described in ../mandatory.md.
// Saxon is an independent test oracle. Boxic has no JVM dependency.
import java.util.ArrayList;
import java.util.Base64;
import java.nio.charset.StandardCharsets;
import net.sf.saxon.Configuration;
import net.sf.saxon.regex.RegularExpression;
import net.sf.saxon.trans.XPathException;

class Oracle {
    static final Configuration config = new Configuration();

    static String encode(String text) {
        return Base64.getEncoder().encodeToString(text.getBytes(StandardCharsets.UTF_8));
    }

    static void check(String op, String input, String pattern, String flags, String template) throws Exception {
        String expected;
        try {
            RegularExpression regex = config.compileRegularExpression(pattern, flags, "XP20", new ArrayList<>());
            if (op.equals("matches")) {
                expected = String.valueOf(regex.containsMatch(input));
            } else if (regex.containsMatch("")) {
                expected = "error";
            } else if (op.equals("split")) {
                var values = new ArrayList<String>();
                var it = regex.tokenize(input);
                for (var item = it.next(); item != null; item = it.next()) {
                    values.add(encode(item.getStringValue()));
                }
                expected = "list:" + String.join(",", values);
            } else {
                expected = "text:" + encode(regex.replace(input,template).toString());
            }
        } catch (XPathException e) {
            expected = "error";
        }
        System.out.println(String.join("\t", op, encode(input), encode(pattern), flags, encode(template), expected));
    }

    public static void main(String[] args) throws Exception {
        String[] inputs = {"", "a", "ab", "abcd", "B", "aab", "a\nb", "a\n", "\n", "a\rb", "a b", "a.b", "23β", "😊", "a:b", "a#", "abcde"};
        String[] patterns = {
            ".", "[.]", "a.b", "a$", "^b", "^$", "\\s", "\\S", "\\d+", "\\w", "\\i\\c*",
            "[a-z-[aeiou]]", "[a-z-[a-z-[b]]]", "[^b]", "\\p{L}", "\\P{Nd}", "\\p{IsBasicLatin}",
            "\\p{IsGreek}", "(a)?b\\1", "(a|b)\\1", "(a)|(b)\\1", "a+?", "a{1,2}", "a{1,}", "a{2,1}",
            "a{", "a}", "a{,2}", "a{z}", "a]", "[a", "[z-a]", "[a-b-c]", "[a-]", "[--a]",
            "(a\\1)", "(a(b)\\1)", "(a(b)\\2)", "(?=b)", "(?:ab)", "a++", "(a)\\10", "[\\1]",
            "\\0", "\\q", "a b", "a #", "[ ]", "a|b", "a*", "a?", "^(a)(b)(c)(d)(e)()()()()()\\10$"
        };
        for (String pattern : patterns) {
            for (String input : inputs) {
                for (String flag : new String[]{"", "i", "s", "m", "x", "ix"}) {
                    check("matches", input, pattern, flag, "");
                }
                if (!input.isEmpty()) check("split", input, pattern, "", "");
            }
        }
        for (String pattern : new String[]{"(a)", "(a)(b)", "(a)|(b)", "(.)", "a+", "a+?", "[a-z-[b]]", "a*", "a{", "(a)?b\\1"}) {
            for (String input : inputs) {
                for (String replacement : new String[]{"X", "$0", "$1", "$23", "$9", "$1$0", "\\$", "\\\\"}) {
                    check("replace", input, pattern, "", replacement);
                }
            }
        }
    }
}
