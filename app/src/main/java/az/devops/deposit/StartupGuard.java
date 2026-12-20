package az.devops.deposit;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.context.event.ApplicationReadyEvent;
import org.springframework.context.event.EventListener;
import org.springframework.stereotype.Component;

@Component
public class StartupGuard {

    private static final Logger log = LoggerFactory.getLogger(StartupGuard.class);

    private final AppProperties properties;

    public StartupGuard(AppProperties properties) {
        this.properties = properties;
    }

    @EventListener(ApplicationReadyEvent.class)
    public void verify() {
        if (properties.simulateFailure()) {
            log.error("Simulated faulty release, version={}", properties.version());
            throw new IllegalStateException("Simulated faulty release");
        }
        log.info("Deposit API started, version={}", properties.version());
    }
}
