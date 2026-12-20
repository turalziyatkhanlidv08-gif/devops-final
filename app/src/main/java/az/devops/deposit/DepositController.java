package az.devops.deposit;

import jakarta.validation.Valid;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;

@RestController
@RequestMapping("/api/deposits")
public class DepositController {

    private static final Logger log = LoggerFactory.getLogger(DepositController.class);

    private final DepositRepository repository;

    public DepositController(DepositRepository repository) {
        this.repository = repository;
    }

    @GetMapping
    public List<Deposit> list() {
        return repository.findAll();
    }

    @GetMapping("/{id}")
    public ResponseEntity<Deposit> get(@PathVariable Long id) {
        return repository.findById(id)
                .map(ResponseEntity::ok)
                .orElseGet(() -> {
                    log.warn("Deposit not found id={}", id);
                    return ResponseEntity.notFound().build();
                });
    }

    @PostMapping
    public ResponseEntity<Deposit> create(@Valid @RequestBody DepositRequest request) {
        Deposit saved = repository.save(new Deposit(request.customer(), request.amount(), request.currency()));
        log.info("Deposit created id={} currency={} amount={}", saved.getId(), saved.getCurrency(), saved.getAmount());
        return ResponseEntity.status(HttpStatus.CREATED).body(saved);
    }
}
