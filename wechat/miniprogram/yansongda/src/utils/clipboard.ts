const copy = (data: string): void => {
  if (data === "") {
    return;
  }

  wx.setClipboardData({ data });
};

export default copy;
