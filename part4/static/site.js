const plan = document.querySelector("#plan-form");
if (plan) {
  function showTotal() {
    let cents = Number(plan.dataset.base);
    for (const rider of plan.querySelectorAll("input:checked")) {
      cents += Number(rider.dataset.cents);
    }
    document.querySelector("#total").textContent = "$" + cents / 100;
  }
  plan.addEventListener("change", showTotal);
  window.addEventListener("pageshow", showTotal);
}

const example = document.querySelector("#fill");
if (example) {
  example.addEventListener("click", () => {
    const fields = document.querySelector("#ingest").elements;
    if (["title", "source", "body"].some(name => fields.namedItem(name).value) &&
        !confirm("Replace the form contents with the example?")) return;
    fields.namedItem("title").value = "Blood Pressure Resource Update";
    fields.namedItem("source").value = "local:blood-pressure-resource-update";
    fields.namedItem("body").value = document.querySelector("#sample").content.textContent.trim();
  });
}
