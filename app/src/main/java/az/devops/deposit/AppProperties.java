package az.devops.deposit;

import org.springframework.boot.context.properties.ConfigurationProperties;

@ConfigurationProperties(prefix = "app")
public record AppProperties(String version, String apiKey, boolean simulateFailure) {
}
