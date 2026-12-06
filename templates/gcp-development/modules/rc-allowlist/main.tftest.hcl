run "rc_off_ignores_empty" {
  command = plan

  variables {
    enabled = false
    csv     = ""
  }

  assert {
    condition     = output.allow_capabilities == toset([])
    error_message = "disabled RC should allow an empty allowlist"
  }
}

run "rc_off_ignores_malformed" {
  command = plan

  variables {
    enabled = false
    csv     = "valid.cap,,bad capability"
  }

  assert {
    condition     = contains(output.allow_capabilities, "valid.cap")
    error_message = "disabled RC should still parse non-empty segments without failing plan"
  }
}

run "rc_on_valid_changed_allowlist" {
  command = plan

  variables {
    enabled = true
    csv     = "example.cap.only, github.repo.read"
  }

  assert {
    condition     = output.allow_capabilities == toset(["example.cap.only", "github.repo.read"])
    error_message = "changed operator allowlist must become the binding authorization set"
  }
}

run "rc_on_empty_fails" {
  command = plan

  variables {
    enabled = true
    csv     = "   "
  }

  expect_failures = [var.csv]
}

run "rc_on_empty_segment_fails" {
  command = plan

  variables {
    enabled = true
    csv     = "github.repo.read,,github.repo.write"
  }

  expect_failures = [var.csv]
}

run "rc_on_invalid_characters_fails" {
  command = plan

  variables {
    enabled = true
    csv     = "github.repo.read,bad capability"
  }

  expect_failures = [var.csv]
}
