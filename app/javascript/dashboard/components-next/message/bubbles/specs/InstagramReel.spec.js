import { defineComponent, ref } from 'vue';
import { mount } from '@vue/test-utils';
import InstagramReel from '../InstagramReel.vue';
import { provideMessageContext } from '../../provider.js';

vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));
vi.mock('dashboard/composables/store', () => ({
  useMapGetter: () => ({ value: [] }),
}));
vi.mock('../Base.vue', () => ({
  default: { template: '<div><slot /></div>' },
}));
vi.mock('../Video.vue', () => ({
  default: { template: '<div data-test="video" />' },
}));

const mountReel = dataUrl =>
  mount(
    defineComponent({
      components: { InstagramReel },
      setup() {
        provideMessageContext({
          attachments: ref([{ fileType: 'ig_reel', dataUrl }]),
        });
      },
      template: '<InstagramReel />',
    })
  );

describe('InstagramReel', () => {
  it('embeds a reel page link and links to Instagram', () => {
    const url = 'https://www.instagram.com/reel/Dg7pngVo4TB/';
    const wrapper = mountReel(url);

    expect(wrapper.find('iframe').attributes('src')).toBe(`${url}embed/`);
    expect(wrapper.find('a').attributes('href')).toBe(url);
  });

  it('only links to a page that cannot be embedded', () => {
    const url = 'https://www.instagram.com/share/BAtoken';
    const wrapper = mountReel(url);

    expect(wrapper.find('iframe').exists()).toBe(false);
    expect(wrapper.find('[data-test="video"]').exists()).toBe(false);
    expect(wrapper.find('a').attributes('href')).toBe(url);
  });

  it('plays a direct video file', () => {
    const wrapper = mountReel('https://lookaside.fbsbx.com/video?id=1');

    expect(wrapper.find('[data-test="video"]').exists()).toBe(true);
    expect(wrapper.find('iframe').exists()).toBe(false);
  });

  it('says the reel is unavailable when Meta sent no link', () => {
    expect(mountReel(null).text()).toContain('INSTAGRAM_REEL_UNAVAILABLE');
  });
});
