import { Controller } from "@hotwired/stimulus";

// Plain-form host for the shared project options partial: opens the dropdown, writes the picked
// project into the hidden field and label, and moves the check mark.
export default class extends Controller {
  static targets = ["dropdown", "input", "label"];

  connect() {
    this.boundOutside = (event) => {
      if (!this.element.contains(event.target)) this.close();
    };
    document.addEventListener("click", this.boundOutside);
  }

  disconnect() {
    document.removeEventListener("click", this.boundOutside);
  }

  toggle() {
    this.dropdownTarget.classList.toggle("hidden");
  }

  close() {
    this.dropdownTarget.classList.add("hidden");
  }

  select(event) {
    const { projectId = "", projectName } = event.currentTarget.dataset;
    this.inputTarget.value = projectId;
    this.labelTarget.textContent = projectName;
    this.dropdownTarget.querySelectorAll(".project-option").forEach((option) => {
      const checked = (option.dataset.projectId || "") === projectId;
      option.querySelector("[data-project-check]")?.classList.toggle("invisible", !checked);
    });
    this.close();
  }
}
