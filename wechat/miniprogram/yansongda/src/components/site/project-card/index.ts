import type { Project } from "types/site";

const EMPTY: Project = { name: "", description: "", url: "" };

Component({
  properties: {
    project: {
      type: Object,
      value: EMPTY,
    },
  },
  methods: {
    onTap() {
      const { url } = this.data.project as Project;

      this.triggerEvent("select", { url });
    },
  },
});
