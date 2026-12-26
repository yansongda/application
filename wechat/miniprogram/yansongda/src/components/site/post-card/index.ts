import type { PostSummary } from "types/site";

const EMPTY: PostSummary = {
  id: "",
  title: "",
  description: "",
  date: "",
  categories: [],
  link: "",
};

Component({
  properties: {
    post: {
      type: Object,
      value: EMPTY,
    },
  },
  methods: {
    onTap() {
      const { id } = this.data.post as PostSummary;

      this.triggerEvent("select", { id });
    },
  },
});
