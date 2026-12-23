(function () {
    var h = React.createElement;
    function box(props) { return h('div', {id: props.id}, props.children); }
    window.dash_mantine_components = {
        Accordion: box, Button: box, LineChart: box, MantineProvider: box, MenuTarget: box,
        NumberInput: box, Slider: box, Title: box, appNotifications: {}
    };
})();
