package az.devops.deposit;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

import java.net.InetAddress;
import java.net.UnknownHostException;
import java.util.LinkedHashMap;
import java.util.Map;

@RestController
@RequestMapping("/api")
public class OpsController {

    private static final Logger log = LoggerFactory.getLogger(OpsController.class);
    private static final int MAX_MILLIS = 2000;

    private final AppProperties properties;

    public OpsController(AppProperties properties) {
        this.properties = properties;
    }

    @GetMapping("/info")
    public Map<String, Object> info() throws UnknownHostException {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("version", properties.version());
        body.put("pod", InetAddress.getLocalHost().getHostName());
        body.put("apiKeyLoadedFromVault", properties.apiKey() != null && !properties.apiKey().isBlank());
        body.put("apiKeyFingerprint", fingerprint(properties.apiKey()));
        return body;
    }

    @GetMapping("/load")
    public Map<String, Object> load(@RequestParam(defaultValue = "200") int ms) {
        int bounded = Math.min(Math.max(ms, 1), MAX_MILLIS);
        long end = System.nanoTime() + bounded * 1_000_000L;
        double acc = 0;
        while (System.nanoTime() < end) {
            acc += Math.sqrt(acc + 1);
        }
        return Map.of("burnedMs", bounded, "result", acc);
    }

    @GetMapping("/slow")
    public Map<String, Object> slow(@RequestParam(defaultValue = "800") int ms) throws InterruptedException {
        int bounded = Math.min(Math.max(ms, 1), MAX_MILLIS);
        Thread.sleep(bounded);
        log.warn("Slow request served ms={}", bounded);
        return Map.of("sleptMs", bounded);
    }

    @GetMapping("/error")
    public Map<String, Object> error() {
        log.error("Simulated server error requested");
        throw new ResponseStatusException(HttpStatus.INTERNAL_SERVER_ERROR, "simulated failure");
    }

    private static String fingerprint(String value) {
        if (value == null || value.length() < 4) {
            return "none";
        }
        return "****" + value.substring(value.length() - 4);
    }
}
